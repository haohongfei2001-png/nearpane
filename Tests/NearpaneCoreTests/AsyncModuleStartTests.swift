import Foundation
import Testing
@testable import NearpaneCore

@MainActor private final class ModuleStartPause {
    let entered = AsyncStream<Void>.makeStream()
    private var continuation: CheckedContinuation<Bool, Never>?
    private(set) var calls = 0
    func check() async -> Bool {
        calls += 1
        return await withCheckedContinuation { continuation in
            self.continuation = continuation
            entered.continuation.yield()
        }
    }
    func finish(_ allowed: Bool) { continuation?.resume(returning: allowed); continuation = nil }
}

@MainActor struct AsyncModuleStartTests {
    @Test func stoppingTheHostDuringInitialValidationDoesNotFinishStartingAndASecondStartStillWorks() async {
        let gate = ModuleStartPause(), module = TrackingModule()
        var configuration = HostConfiguration()
        configuration.modules = [.init(id: BuiltinCatalog.lyrics, enabled: true)]
        let host = HostSession(store: MemoryConfigurationStore(configuration), includeSampleModules: false,
            coreFactories: [BuiltinCatalog.lyrics: { module }], publicRelease: true,
            moduleMayStart: { _ in await gate.check() })
        var entered = gate.entered.stream.makeAsyncIterator()
        let first = Task { await host.start() }
        _ = await entered.next()
        host.stop()
        gate.finish(true)
        await first.value
        #expect(!host.isRunning && module.starts == 0)
        #expect(host.registry.states[BuiltinCatalog.lyrics] == .disabled)
        let retry = Task { await host.start() }
        _ = await entered.next()
        gate.finish(true)
        await retry.value
        #expect(host.isRunning && module.starts == 1)
        host.stop()
        #expect(module.stops == 1)
    }

    @Test func aPendingStartKeepsOtherModulesResponsiveAndDuplicateRequestsShareValidation() async throws {
        let gate = ModuleStartPause(), diagnostics = Diagnostics()
        let registry = ModuleRegistry(bus: SnapshotBus(diagnostics: diagnostics), diagnostics: diagnostics,
            defaultEnabled: [], mayStart: { id in id == "a" ? await gate.check() : true })
        let first = TrackingModule(), second = TrackingModule()
        try registry.register(.init(id: "a", name: "A", symbol: "a")) { first }
        try registry.register(.init(id: "b", name: "B", symbol: "b")) { second }
        var entered = gate.entered.stream.makeAsyncIterator()
        let start = Task { try await registry.setEnabled("a", true) }
        _ = await entered.next()
        #expect(registry.states["a"] == .enabling && first.starts == 0)
        try await registry.setEnabled("b", true)
        try registry.move("a", by: 1)
        let duplicateEntered = AsyncStream<Void>.makeStream()
        let duplicate = Task {
            duplicateEntered.continuation.yield()
            try await registry.setEnabled("a", true)
        }
        var duplicateEvents = duplicateEntered.stream.makeAsyncIterator()
        _ = await duplicateEvents.next()
        #expect(second.starts == 1 && gate.calls == 1)
        gate.finish(true)
        try await start.value; try await duplicate.value
        #expect(first.starts == 1 && second.starts == 1 && gate.calls == 1)
        #expect(registry.preferences.map(\.id) == ["b", "a"])
        #expect(registry.preferences.allSatisfy { $0.enabled })
        registry.stopAll()
    }

    @Test(arguments: [false, true])
    func disablingOrStoppingDuringValidationCannotResurrectTheBoard(stopAll: Bool) async throws {
        let gate = ModuleStartPause(), diagnostics = Diagnostics()
        let bus = SnapshotBus(diagnostics: diagnostics)
        let registry = ModuleRegistry(bus: bus, diagnostics: diagnostics, defaultEnabled: [], mayStart: { _ in await gate.check() })
        let module = TrackingModule()
        try registry.register(.init(id: "a", name: "A", symbol: "a")) { module }
        var entered = gate.entered.stream.makeAsyncIterator()
        let start = Task { try await registry.setEnabled("a", true) }
        _ = await entered.next()
        if stopAll { registry.stopAll() }
        else { try await registry.setEnabled("a", false) }
        gate.finish(true)
        await #expect(throws: CancellationError.self) { try await start.value }
        #expect(module.starts == 0 && registry.preferences.first?.enabled == false)
        #expect(registry.states["a"] == .disabled && bus.moduleSnapshots["a"] == nil)
    }

    @Test func aRejectedStartRestoresItsOwnPreferenceAfterModuleReordering() async throws {
        let gate = ModuleStartPause(), diagnostics = Diagnostics()
        let registry = ModuleRegistry(bus: SnapshotBus(diagnostics: diagnostics), diagnostics: diagnostics,
            defaultEnabled: [], mayStart: { id in id == "a" ? await gate.check() : true })
        let first = TrackingModule(), second = TrackingModule()
        try registry.register(.init(id: "a", name: "A", symbol: "a")) { first }
        try registry.register(.init(id: "b", name: "B", symbol: "b")) { second }
        var entered = gate.entered.stream.makeAsyncIterator()
        let start = Task { try await registry.setEnabled("a", true) }
        _ = await entered.next()
        try await registry.setEnabled("b", true)
        try registry.move("a", by: 1)
        let savedDuringValidation = registry.preferences
        #expect(savedDuringValidation.filter(\.enabled).map(\.id) == ["b"])
        #expect(registry.states["a"] == .enabling)
        gate.finish(false)
        await #expect(throws: RegistryError.notInstalled) { try await start.value }
        #expect(registry.preferences.first(where: { $0.id == "a" })?.enabled == false)
        #expect(registry.preferences.first(where: { $0.id == "b" })?.enabled == true)
        #expect(first.starts == 0 && second.starts == 1)
        registry.stopAll()
    }
}
