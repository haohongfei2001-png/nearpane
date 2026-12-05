import Darwin
import Foundation
import Testing
import RiftletCore
@testable import RiftletAdapters

@MainActor
struct BrowserReceiverTests {
    @Test func aBrowserNameCannotTurnAnotherLiveProcessIntoTheReceiver() throws {
        let birth = try #require(KernelProcessBirth.read(pid: getpid()))
        let executable = try #require(ChromeProcessIdentity.kernelExecutablePath(getpid()))
        for browser in AttachmentBrowser.allCases {
            let claimed = try #require(ChromeProcessIdentity(birth: birth,
                applicationID: browser.rawValue, terminated: false, launchDate: nil,
                executablePath: executable))
            #expect(claimed.isCurrent())
            #expect(!claimed.isSupportedBrowserProcess())
            #expect(ChromeProcessIdentity.read(pid: getpid(), applicationID: browser.rawValue) == nil)
        }
    }

    @Test func aReusedPIDCannotRestoreAnEarlierBrowserReceiver() throws {
        let current = try #require(KernelProcessBirth.read(pid: getpid()))
        let executable = try #require(ChromeProcessIdentity.kernelExecutablePath(getpid()))
        var record = proc_bsdinfo()
        record.pbi_pid = UInt32(getpid())
        record.pbi_start_tvsec = current.seconds + 1
        record.pbi_start_tvusec = current.microseconds
        let otherLaunch = try #require(KernelProcessBirth(requestedPID: getpid(), record: record,
            bytesRead: Int32(MemoryLayout<proc_bsdinfo>.size)))
        let stale = try #require(ChromeProcessIdentity(birth: otherLaunch,
            applicationID: AttachmentBrowser.chrome.rawValue, terminated: false, launchDate: nil,
            executablePath: executable))
        #expect(!stale.isCurrent())
        #expect(!stale.isSupportedBrowserProcess())
        #expect(!ChromeProcessIdentity.supports("com.apple.Safari"))
        #expect(!ChromeProcessIdentity.supports("com.example.unrelated"))
    }
}
