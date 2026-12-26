import Foundation
import Observation

/// One bit per deliberate feature interaction, never a key, title, URL or text.
public enum UsageFeature: Int, Sendable {
    case screenshot = 1, notebook = 2, tasks = 4, music = 8, dot = 16
}

struct UsageWindow: Codable, Equatable, Sendable {
    struct Row: Codable, Equatable, Sendable {
        let day: Int
        var build: Int
        var flags: Int
    }
    struct Batch: Codable, Equatable, Sendable {
        var channel = "stable"
        var v = 1
        let id: String
        let first: Int
        var days: [Row]
    }

    var batch: Batch
    var lastAttempt: Int?
    init(day: Int) {
        batch = Batch(id: UUID().uuidString.lowercased(), first: day, days: [])
    }
    static func today(_ now: Date = Date()) -> Int {
        Int(floor((now.timeIntervalSince1970 + 28800) / 86400))
    }

    mutating func record(_ feature: UsageFeature?, day: Int, build: Int) -> Bool {
        guard day >= batch.first, day >= (batch.days.last?.day ?? day) else { return false }
        let bit = feature?.rawValue ?? 0
        if let row = batch.days.last, row.day == day {
            guard row.flags | bit != row.flags || build > row.build else { return false }
            batch.days[batch.days.count-1] = Row(day: day, build: max(build, row.build), flags: row.flags | bit)
        } else {
            batch.days.removeAll { $0.day < day - 6 }
            batch.days.append(Row(day: day, build: build, flags: bit))
        }
        return true
    }

    /// A decoded defaults value is not yet a valid consent record. The
    /// client can only produce canonical random identifiers, one protocol and
    /// channel, and up to seven ordered daily rows containing five bits.
    /// Validate this boundary before restoring consent or emitting a payload.
    var isValidPersistedConsent: Bool {
        guard batch.channel == "stable", batch.v == 1,
              UUID(uuidString: batch.id)?.uuidString.lowercased() == batch.id,
              batch.first >= 0, (1...7).contains(batch.days.count),
              let lastDay = batch.days.last?.day, lastDay >= batch.first else { return false }
        var previousDay: Int?
        for row in batch.days {
            guard row.day >= batch.first, row.day >= lastDay - 6,
                  previousDay.map({ row.day > $0 }) ?? true,
                  row.build > 0, (0...31).contains(row.flags) else { return false }
            previousDay = row.day
        }
        if let lastAttempt, !(batch.first...lastDay).contains(lastAttempt) { return false }
        // A valid older window can survive long offline periods or a backwards
        // system clock adjustment. Do not silently revoke valid consent for
        // those reasons; the ordinary per-day scheduler controls transmission.
        return true
    }

    mutating func take(day: Int) -> Batch? {
        guard isValidPersistedConsent, day > (lastAttempt ?? -1), batch.days.last?.day == day else { return nil }
        lastAttempt = day
        return batch
    }
}

private final class UsageTransport: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    static func send(_ batch: UsageWindow.Batch) async {
        guard !Task.isCancelled, let payload = try? JSONEncoder().encode(batch),
              let url = URL(string: "https://nearpane-usage.haohongfei2001.workers.dev/v1/daily") else { return }
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.httpShouldSetCookies = false
        config.allowsExpensiveNetworkAccess = false
        config.allowsConstrainedNetworkAccess = false
        config.timeoutIntervalForResource = 12
        let session = URLSession(configuration: config, delegate: UsageTransport(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url, timeoutInterval: 8)
        request.httpMethod = "POST"
        request.httpBody = payload
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Nearpane", forHTTPHeaderField: "User-Agent")
        guard !Task.isCancelled else { return }
        _ = try? await session.data(for: request)
        // Successful or offline: never retry on the interaction path. Tomorrow's
        // batch also carries the previous six days, merged idempotently.
    }
}

@MainActor @Observable public final class UsageMeter {
    public private(set) var available = false
    public private(set) var enabled = false
    @ObservationIgnored private var window: UsageWindow?
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var sending: Task<Void, Never>?
    @ObservationIgnored private var store: UserDefaults?
    @ObservationIgnored private var delay: Duration = .seconds(90)
    typealias SendBatch = @Sendable (UsageWindow.Batch) async -> Void
    @ObservationIgnored private var send: SendBatch = { _ in }
    static let key = "consentedUsageWindowV1"
    // A local rate limit only. Never copy an opted-out batch, identifier,
    // feature, timestamp or build into the next consent window.
    static let nextAllowedDayKey = "usageNextAllowedDayV1"
    @ObservationIgnored private let now: @MainActor () -> Date

    public init() { now = { Date() } }
    init(now: @escaping @MainActor () -> Date) { self.now = now }
    deinit { timer?.cancel(); sending?.cancel() }

    static func allowed(distribution: Bool, installed: Bool, test: Bool, environment: [String: String]) -> Bool {
        distribution && installed && !test &&
            !environment.keys.contains { $0.hasPrefix("NEARPANE_") || $0.hasPrefix("XCTest") ||
                $0 == "CI" || $0 == "GITHUB_ACTIONS" || $0 == "XCODE_RUNNING_FOR_PREVIEWS" }
    }

    public func startRelease(exclude: Bool) {
        #if !DEBUG
        let bundle = Bundle.main
        let path = bundle.bundleURL.standardizedFileURL.path
        let home = FileManager.default.homeDirectoryForCurrentUser
        let standard = path == "/Applications/Nearpane.app" || path == home.appendingPathComponent("Applications/Nearpane.app").path
        let signedChannel = PublicReleasePreset.isActive &&
            bundle.object(forInfoDictionaryKey: "NearpaneUsageChannel") as? String == "stable" &&
            bundle.object(forInfoDictionaryKey: "NearpaneSourceState") as? String == "clean"
        guard Self.allowed(distribution: signedChannel, installed: standard, test: exclude,
                           environment: ProcessInfo.processInfo.environment),
              ProcessInfo.processInfo.arguments.count == 1,
              let defaults = UserDefaults(suiteName: "com.holdsnow.nearpane.usage"),
              !defaults.bool(forKey: "excludeThisMac") else { return }
        configure(store: defaults, delay: .seconds(90), send: UsageTransport.send)
        #endif
    }

    func configure(store: UserDefaults, delay: Duration, send: @escaping SendBatch) {
        guard !available else { return }
        self.store = store
        self.delay = delay
        self.send = send
        available = true
        if store.integer(forKey: Self.nextAllowedDayKey) <= UsageWindow.today(now()) {
            store.removeObject(forKey: Self.nextAllowedDayKey)
        }
        if let data = store.data(forKey: Self.key), data.count < 2048,
           let current = try? JSONDecoder().decode(UsageWindow.self, from: data),
           current.isValidPersistedConsent {
            window = current
            enabled = true
            tick(nil)
        }
    }

    private func cancelPendingWork() {
        timer?.cancel()
        timer = nil
        sending?.cancel()
        sending = nil
    }

    // Retiring a host ends its access to the shared consent record. It is
    // not an opt-out: the next session must read the user's current choice.
    func stop() {
        cancelPendingWork()
        available = false
        enabled = false
        window = nil
    }

    // A refused quit can restart this same HostSession after its final
    // save. Re-read consent instead of reviving the retired window.
    func resumeIfConfigured() {
        guard !available, let store else { return }
        configure(store: store, delay: delay, send: send)
    }

    public func setEnabled(_ value: Bool) {
        guard available, value != enabled else { return }
        enabled = value
        let today = UsageWindow.today(now())
        if value {
            window = UsageWindow(day: today)
            if store?.integer(forKey: Self.nextAllowedDayKey) == today + 1 {
                window?.lastAttempt = today
                store?.removeObject(forKey: Self.nextAllowedDayKey)
            }
            tick(nil)
        } else {
            cancelPendingWork()
            // Clock rollback must not forget an attempt made on a later day.
            // This one expiry day contains no identifier or usage flags.
            if let attempt = window?.lastAttempt, attempt >= today,
               attempt >= (store?.integer(forKey: Self.nextAllowedDayKey) ?? 0) {
                store?.set(attempt + 1, forKey: Self.nextAllowedDayKey)
            }
            window = nil
            store?.removeObject(forKey: Self.key)
        }
    }

    public func used(_ feature: UsageFeature) {
        guard enabled else { return }
        tick(feature)
    }

    public func resumed() {
        guard enabled else { return }
        tick(nil)
    }

    private func persist() {
        if let window, let data = try? JSONEncoder().encode(window) {
            store?.set(data, forKey: Self.key)
        }
    }

    private func tick(_ feature: UsageFeature?) {
        let today = UsageWindow.today(now())
        if window?.record(feature, day: today, build: PublicReleasePreset.build) == true { persist() }
        guard timer == nil else { return }
        let wait: Duration
        if (window?.lastAttempt ?? -1) < today, today >= nextAllowedDay {
            wait = delay
        } else {
            let boundary = Double(today + 1) * 86400 - 28800
            wait = .seconds(max(1, boundary - now().timeIntervalSince1970))
        }
        timer = Task { [weak self] in
            do { try await Task.sleep(for: wait, tolerance: .seconds(1)) } catch { return }
            guard !Task.isCancelled else { return }
            self?.flushOrRollOver()
        }
    }

    private var nextAllowedDay: Int { store?.integer(forKey: Self.nextAllowedDayKey) ?? 0 }

    private func flushOrRollOver() {
        timer = nil
        guard enabled else { return }
        let day = UsageWindow.today(now())
        if day >= nextAllowedDay, let batch = window?.take(day: day) {
            persist()
            if nextAllowedDay > 0 { store?.removeObject(forKey: Self.nextAllowedDayKey) }
            let deliver = send
            sending = Task.detached(priority: .utility) {
                guard !Task.isCancelled else { return }
                await deliver(batch)
            }
        }
        tick(nil)
    }
}
