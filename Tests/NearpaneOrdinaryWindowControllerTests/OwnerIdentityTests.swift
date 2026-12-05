import AppKit
import Testing
@testable import NearpaneOrdinaryWindowRuntime

struct OwnerIdentityTests {
    private final class App: OrdinaryApplicationReference {
        let processIdentifier: pid_t = 101
        var bundleIdentifier: String? = "net.example.test"
        var executableURL: URL? = URL(fileURLWithPath: "/ordinary.app/Contents/MacOS/ordinary")
        var activationPolicy: NSApplication.ActivationPolicy = .regular
        var isTerminated = false
    }

    private final class Probe {
        let app = App()
        let owner = OrdinaryOwnerIdentity()
        var launches: [UInt64] = []
        var digest = Data([1])
        var inode: ino_t = 1
        var lookups = 0, samples = 0, signatures = 0
        var allowLookup = true
        func verify(using receivingOwner: OrdinaryOwnerIdentity? = nil,
                    retained: (any OrdinaryApplicationReference)? = nil) throws {
            try (receivingOwner ?? owner).verify(101, launch: 200, bundle: "net.example.test", kernel: { pid in
                self.samples += 1
                return OrdinaryProcessImage(pid: pid, launch: self.launches.isEmpty ? 200 : self.launches.removeFirst(),
                    executable: URL(fileURLWithPath: "/ordinary.app/Contents/MacOS/ordinary"),
                    device: 1, inode: self.inode)
            }, signing: { _ in self.signatures += 1; return self.digest }, find: { _ in
                if let retained { return retained }
                self.lookups += 1
                return self.allowLookup ? self.app : nil
            })
        }
    }

    @Test func testLiveOwnerSurvivesUnavailableAppLookupWhileKernelAndSignatureStayPositive() throws {
        let probe = Probe()
        try probe.verify()
        probe.allowLookup = false
        try probe.verify()
        #expect(probe.lookups == 1)
        #expect(probe.samples == 4)
    }

    @Test func testAnAlreadyReadApplicationStillNeedsFreshOwnerEvidence() throws {
        let app = App(), owner = OrdinaryOwnerIdentity()
        var probes = 0, signatures = 0, suppliedObjects = 0
        func verify(_ launch: UInt64 = 200, endingLaunch: UInt64 = 200) throws {
            let initialProbes = probes
            try owner.verify(101, launch: 200, bundle: "net.example.test", kernel: { pid in
                probes += 1
                return OrdinaryProcessImage(pid: pid,
                    launch: probes == initialProbes + 1 ? launch : endingLaunch,
                    executable: URL(fileURLWithPath: "/ordinary.app/Contents/MacOS/ordinary"),
                    device: 1, inode: 1)
            }, signing: { _ in signatures += 1; return Data([1]) }, find: { pid in
                suppliedObjects += 1
                return pid == app.processIdentifier ? app : nil
            })
        }
        try verify()
        #expect(probes == 2 && signatures == 1 && suppliedObjects == 1)
        // The original app object is retained, but a later observation must
        // again prove the live process and signature, including its closing image.
        try verify()
        #expect(probes == 4 && signatures == 2 && suppliedObjects == 1)
        #expect(throws: Refusal.self) { try verify(201) }
        #expect(throws: Refusal.self) { try verify(endingLaunch: 201) }
        app.isTerminated = true
        #expect(throws: Refusal.self) { try verify() }
        #expect(suppliedObjects == 1)
    }

    @Test func testPreparedApplicationSurvivesTheOwnerHandoffWithoutAnotherLookup() throws {
        let probe = Probe()
        #expect(probe.owner.retainedApplication == nil)
        try probe.verify()
        let application = try #require(probe.owner.retainedApplication)
        #expect(application === probe.app)
        probe.allowLookup = false
        let receivingOwner = OrdinaryOwnerIdentity()
        try probe.verify(using: receivingOwner, retained: application)
        #expect(probe.lookups == 1)
        #expect(probe.samples == 4 && probe.signatures == 2)
        // Each owner retains its own witness, while subsequent checks keep using
        // the same live AppKit object without an application registry lookup.
        try probe.verify(using: receivingOwner)
        #expect(probe.lookups == 1)
        #expect(probe.samples == 6 && probe.signatures == 3)
    }

    @Test(arguments: ["birth", "closingBirth", "executable", "bundle", "terminated", "nonregular"])
    func testOwnerHandoffStillRejectsChangedLiveEvidence(_ change: String) throws {
        let probe = Probe()
        try probe.verify()
        let application = try #require(probe.owner.retainedApplication)
        probe.allowLookup = false
        switch change {
        case "birth": probe.launches = [201]
        case "closingBirth": probe.launches = [200, 201]
        case "executable": probe.app.executableURL = URL(fileURLWithPath: "/other.app/Contents/MacOS/other")
        case "bundle": probe.app.bundleIdentifier = "net.example.other"
        case "terminated": probe.app.isTerminated = true
        default: probe.app.activationPolicy = .accessory
        }
        let receivingOwner = OrdinaryOwnerIdentity()
        #expect(throws: Refusal.self) { try probe.verify(using: receivingOwner, retained: application) }
        #expect(receivingOwner.retainedApplication == nil)
        #expect(probe.lookups == 1)
    }

    @Test func testFailedFirstLookupCannotBind() {
        let probe = Probe()
        probe.allowLookup = false
        #expect(throws: Refusal.self) { try probe.verify() }
        #expect(probe.owner.retainedApplication == nil)
    }

    @Test func testProcessGenerationMustMatchBeforeAndAfterRead() throws {
        let probe = Probe()
        try probe.verify()
        probe.launches = [200, 201]
        #expect(throws: Refusal.self) { try probe.verify() }
        probe.launches = [201]
        #expect(throws: Refusal.self) { try probe.verify() }
    }

    @Test func testChangedExecutableOrSignatureCannotInheritAuthorization() throws {
        let probe = Probe()
        try probe.verify()
        probe.inode = 2
        #expect(throws: Refusal.self) { try probe.verify() }
        probe.inode = 1
        probe.digest = Data([2])
        #expect(throws: Refusal.self) { try probe.verify() }
        probe.digest = Data([1])
        probe.app.executableURL = URL(fileURLWithPath: "/different.app/Contents/MacOS/ordinary")
        #expect(throws: Refusal.self) { try probe.verify() }
    }

    @Test func testRetainedAppMustRemainRegularLiveAndBoundToSameBundle() throws {
        let probe = Probe()
        try probe.verify()
        probe.app.activationPolicy = .accessory
        #expect(throws: Refusal.self) { try probe.verify() }
        probe.app.activationPolicy = .regular
        probe.app.isTerminated = true
        #expect(throws: Refusal.self) { try probe.verify() }
        probe.app.isTerminated = false
        probe.app.bundleIdentifier = "net.example.other"
        #expect(throws: Refusal.self) { try probe.verify() }
    }
}
