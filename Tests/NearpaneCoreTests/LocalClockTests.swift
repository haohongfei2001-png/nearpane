import Foundation
import Testing
@testable import NearpaneCore

@MainActor struct LocalClockTests {
    @Test func productCatalogStartsWithNotesWhileClockAndLegacySamplesRemainOptIn() async throws {
        let store = MemoryConfigurationStore()
        let host = HostSession(store: store, includeSampleModules: false)
        await host.start()
        #expect(host.registry.manifests.map(\.id) == [BuiltinCatalog.voice, BuiltinCatalog.screenshots, BuiltinCatalog.files, BuiltinCatalog.memo, BuiltinCatalog.tasks, BuiltinCatalog.clock, BuiltinCatalog.desktop])
        #expect(host.registry.states[BuiltinCatalog.memo] == .resident)
        #expect(host.registry.states[BuiltinCatalog.tasks] == .disabled)
        #expect(host.registry.pinnedModules.isEmpty)
        #expect(await host.handle(.setEnabled(BuiltinCatalog.calendar, true)) != .accepted)
        #expect(host.permissions.requests.isEmpty)
        #expect(await host.handle(.setEnabled(BuiltinCatalog.clock, true)) == .accepted)
        let before = Date.now
        #expect(await host.handle(.module(BuiltinCatalog.clock, .refresh)) == .accepted)
        let snapshot = try #require(host.bus.moduleSnapshots[BuiltinCatalog.clock]?.snapshot)
        #expect([LocalClock.time(before), LocalClock.time(.now)].contains(snapshot.message))
        #expect(await host.handle(.expand(BuiltinCatalog.clock)) == .accepted)
        await host.handle(.collapse)
        host.stop()
    }

    @Test func legacyOrderingAndExtraZoneSurviveRestartWithoutRevivingUnavailableSamples() async throws {
        let store = MemoryConfigurationStore()
        var config = HostConfiguration()
        let oldNote = ModulePreference(id: BuiltinCatalog.notes, enabled: true)
        let oldCalendar = ModulePreference(id: BuiltinCatalog.calendar, enabled: true, pinned: false)
        config.modules = [.init(id: BuiltinCatalog.voice, enabled: true),
                          .init(id: BuiltinCatalog.screenshots, enabled: true),
                          .init(id: BuiltinCatalog.desktop, enabled: true), oldNote,
                          .init(id: BuiltinCatalog.clock, enabled: true), oldCalendar]
        try await store.save(config)
        let host = HostSession(store: store, includeSampleModules: false)
        await host.start()
        #expect(host.registry.pinnedModules.isEmpty)
        var presentations = 0
        host.presentationChanged = { presentations += 1 }
        await host.setClockTimeZone("Asia/Shanghai")
        #expect(presentations == 0)
        await host.setClockTimeZone("Invalid/Zone")
        await host.handle(.setPinned(BuiltinCatalog.clock, false))
        #expect(store.value.modules.filter { ![BuiltinCatalog.memo, BuiltinCatalog.tasks, BuiltinCatalog.files].contains($0.id) }.map(\.id) == config.modules.map(\.id))
        #expect(store.value.modules.contains(oldNote) && store.value.modules.contains(oldCalendar))
        host.stop()
        await host.start()
        #expect(host.configuration.clockTimeZoneID == "Asia/Shanghai")
        #expect(host.registry.pinnedModules.isEmpty && host.registry.states[BuiltinCatalog.clock] == .resident)
        // A retired pin preference cannot hide an enabled clock from the ordered stack.
        let layout = LayoutComposer.compose(width: 240, height: 832, pinnedCount: 0, expanded: false,
            content: .toolsOnly, voiceEnabled: false, trayEnabled: false, toolOrder: [BuiltinCatalog.clock])
        #expect(layout.additionalTools[BuiltinCatalog.clock]?.height == 32)
        #expect(host.registry.states[BuiltinCatalog.notes] == nil)
        await host.setClockTimeZone(nil)
        #expect(store.value.clockTimeZoneID == nil)
        host.stop()
    }

    @Test func clockFormatsTheSameInstantForDifferentZonesAndTheirDaylightSavingRules() throws {
        let utc = try #require(TimeZone(identifier: "Etc/UTC"))
        let york = try #require(TimeZone(identifier: "America/New_York"))
        let locale = Locale(identifier: "en_GB")
        let format = ISO8601DateFormatter()
        let winter = try #require(format.date(from: "2026-01-15T12:34:00Z"))
        let summer = try #require(format.date(from: "2026-07-15T12:34:00Z"))
        #expect(LocalClock.time(winter, zone: utc, locale: locale) == "12:34")
        #expect(LocalClock.time(winter, zone: york, locale: locale) ==
                LocalClock.time(winter.addingTimeInterval(-5 * 3600), zone: utc, locale: locale))
        #expect(LocalClock.time(summer, zone: york, locale: locale) ==
                LocalClock.time(summer.addingTimeInterval(-4 * 3600), zone: utc, locale: locale))
    }

    @Test func attributedClockPreservesLocalizedTimeAndDayPeriodFields() throws {
        let format = ISO8601DateFormatter()
        let dates = try ["2026-01-15T00:05:00Z", "2026-01-15T12:34:00Z"].map { try #require(format.date(from: $0)) }
        for name in ["en_US", "en_GB", "zh_CN", "zh_TW", "ko_KR", "ar_EG"] {
            let locale = Locale(identifier: name)
            for zoneID in ["Etc/UTC", "Asia/Shanghai"] {
                let zone = try #require(TimeZone(identifier: zoneID))
                for date in dates {
                    let time = LocalClock.attributedTime(date, zone: zone, locale: locale)
                    #expect(String(time.characters) == LocalClock.time(date, zone: zone, locale: locale))
                    let periods = time.runs.filter { $0.attributes.foundation.dateField == .amPM }
                    if name == "en_US" { #expect(!periods.isEmpty) }
                    if name == "en_GB" { #expect(periods.isEmpty) }
                    #expect(time.runs.contains { $0.attributes.foundation.dateField == .hour })
                    #expect(time.runs.contains { $0.attributes.foundation.dateField == .minute })
                    for period in periods { #expect(!time[period.range].characters.isEmpty) }
                }
            }
        }
    }
}
