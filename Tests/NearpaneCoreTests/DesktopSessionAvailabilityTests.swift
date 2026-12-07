import NearpaneCore
import Testing

struct DesktopSessionAvailabilityTests {
    @Test func lateConsoleReadbackRemainsPendingUntilTheSystemActuallyRecovers() {
        var state = DesktopSessionAvailability()
        state.observe(.willSleep, hasAwakeDisplay: false, consoleActive: false, consoleLocked: false)
        #expect(!state.awaitingSystemReadback)
        state.observe(.didWake, hasAwakeDisplay: false, consoleActive: false, consoleLocked: false)
        #expect(state.awaitingSystemReadback)
        // Recovery has no maximum number of samples. A late console is as
        // recoverable as one that was ready on the first wake notification.
        for _ in 0..<12 {
            state.observe(.sample, hasAwakeDisplay: true, consoleActive: false, consoleLocked: false)
            #expect(state.awaitingSystemReadback && state.unavailable)
        }
        state.observe(.sample, hasAwakeDisplay: true, consoleActive: true, consoleLocked: false)
        #expect(!state.unavailable && !state.awaitingSystemReadback)
    }

    @Test func explicitSleepLockAndSessionResignationStopRecoveryPolling() {
        let events: [DesktopSessionAvailability.Event] = [.willSleep, .screensSleep, .locked, .resigned]
        for event in events {
            var state = DesktopSessionAvailability()
            state.observe(.didWake, hasAwakeDisplay: false, consoleActive: false, consoleLocked: false)
            #expect(state.awaitingSystemReadback)
            state.observe(event, hasAwakeDisplay: true, consoleActive: true, consoleLocked: false)
            #expect(state.unavailable && !state.awaitingSystemReadback)
            state.observe(.sample, hasAwakeDisplay: true, consoleActive: true, consoleLocked: false)
            #expect(state.unavailable && !state.awaitingSystemReadback)
        }
    }
}
