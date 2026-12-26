import AppKit
import ApplicationServices

/// Window notifications only invalidate the ordinary boundary snapshot. They do
/// not move windows, intercept input or require a Spaces engine.
@MainActor final class PublicBoundaryObservation {
    private final class Destination { weak var owner: PublicBoundaryObservation? }
    private struct Notice: Sendable { let observer: ObjectIdentifier, name: String }
    private final class Registration: @unchecked Sendable {
        let observer: AXObserver
        // Retain window elements for the lifetime of their registrations.
        let elements: [AXUIElement]
        init(observer: AXObserver, elements: [AXUIElement]) {
            self.observer = observer; self.elements = elements
        }
    }
    private static var destinations: [ObjectIdentifier: Destination] = [:]
    private let queue = DispatchQueue(label: "Nearpane.PublicBoundary.observation", qos: .utility)
    private var registrations: [pid_t: Registration] = [:]
    private var preparing: [pid_t: UUID] = [:]
    private var desired = Set<pid_t>()
    private var notices: [NSObjectProtocol] = []
    private var mouseMonitor: Any?
    var changed: (() -> Void)?
    var dividerDrag: ((CGPoint, CGPoint) -> Void)?
    private var press: CGPoint?
    var tracksDividers = false {
        didSet {
            guard oldValue != tracksDividers else { return }
            press = nil
            if mouseMonitor != nil { installMouseMonitor() }
        }
    }

    isolated deinit { stop() }

    func update(processes: [PublicBoundaryProcess], trusted: Bool) {
        guard trusted else { stop(); return }
        desired = Set(processes.map(\.pid))
        for pid in Array(registrations.keys) where !desired.contains(pid) { detach(pid) }
        for pid in Array(preparing.keys) where !desired.contains(pid) { preparing.removeValue(forKey: pid) }
        for pid in desired where registrations[pid] == nil && preparing[pid] == nil { prepare(pid) }
        guard notices.isEmpty else { return }
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification,
                     NSWorkspace.didActivateApplicationNotification, NSWorkspace.didUnhideApplicationNotification,
                     NSWorkspace.didHideApplicationNotification,
                     NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didWakeNotification] {
            notices.append(NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) {
                [weak self] _ in MainActor.assumeIsolated { self?.changed?() }
            })
        }
        installMouseMonitor()
    }

    private func installMouseMonitor() {
        if let mouseMonitor { NSEvent.removeMonitor(mouseMonitor) }
        let mask: NSEvent.EventTypeMask = tracksDividers ? [.leftMouseDown, .leftMouseUp] : .leftMouseUp
        mouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] event in
            MainActor.assumeIsolated {
                guard let self else { return }
                if event.type == .leftMouseDown {
                    self.press = self.tracksDividers ? event.cgEvent?.location : nil
                    return
                }
                if self.tracksDividers, let press = self.press, let end = event.cgEvent?.location, press != end {
                    self.dividerDrag?(press, end)
                }
                self.press = nil
                self.changed?()
            }
        }
    }

    func stop() {
        for notice in notices { NSWorkspace.shared.notificationCenter.removeObserver(notice) }
        notices.removeAll()
        if let mouseMonitor { NSEvent.removeMonitor(mouseMonitor) }
        press = nil
        mouseMonitor = nil; desired.removeAll(); preparing.removeAll()
        for pid in Array(registrations.keys) { detach(pid) }
    }

    private func detach(_ pid: pid_t) {
        guard let old = registrations.removeValue(forKey: pid) else { return }
        Self.destinations.removeValue(forKey: ObjectIdentifier(old.observer))
        CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(old.observer), .commonModes)
    }

    private func prepare(_ pid: pid_t) {
        let token = UUID(); preparing[pid] = token
        queue.async { [weak self] in
            let registration = Self.registration(pid)
            DispatchQueue.main.async { [weak self] in
                guard let self, preparing[pid] == token else { return }
                preparing.removeValue(forKey: pid)
                guard desired.contains(pid), let registration else { return }
                registrations[pid] = registration
                let destination = Destination(); destination.owner = self
                Self.destinations[ObjectIdentifier(registration.observer)] = destination
                CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(registration.observer), .commonModes)
            }
        }
    }

    private func received(observer: ObjectIdentifier, name: String) {
        if name == kAXWindowCreatedNotification || name == kAXUIElementDestroyedNotification,
           let pid = registrations.first(where: { ObjectIdentifier($0.value.observer) == observer })?.key {
            detach(pid)
            if desired.contains(pid), preparing[pid] == nil { prepare(pid) }
        }
        changed?()
    }

    private nonisolated static func makeObserver(_ pid: pid_t) -> AXObserver? {
        // Sources are attached only to the main run loop. Match the existing
        // minimize observers: enter MainActor synchronously with a value-only
        // notice, rather than transferring CF callback arguments through Task.
        // Keeping the C callback separate also avoids Swift 6.3's region-analysis
        // crash while compiling the background registration/return path.
        let callback: AXObserverCallback = { observer, _, name, _ in
            let notice = Notice(observer: ObjectIdentifier(observer), name: name as String)
            MainActor.assumeIsolated {
                PublicBoundaryObservation.destinations[notice.observer]?.owner?.received(
                    observer: notice.observer, name: notice.name)
            }
        }
        var result: AXObserver?
        guard AXObserverCreate(pid, callback, &result) == .success else { return nil }
        return result
    }

    private nonisolated static func registration(_ pid: pid_t) -> Registration? {
        guard let observer = makeObserver(pid) else { return nil }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.12)
        for name in [kAXWindowCreatedNotification, kAXFocusedWindowChangedNotification,
                     kAXApplicationActivatedNotification, kAXApplicationShownNotification] {
            _ = AXObserverAddNotification(observer, app, name as CFString, nil)
        }
        var raw: CFTypeRef?
        var windows: [AXUIElement] = []
        if AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &raw) == .success,
           let elements = raw as? [AXUIElement] {
            windows = elements
            for element in elements {
                AXUIElementSetMessagingTimeout(element, 0.12)
                for name in [kAXWindowMovedNotification, kAXWindowResizedNotification,
                             kAXMovedNotification, kAXResizedNotification, kAXUIElementDestroyedNotification,
                             kAXWindowMiniaturizedNotification, kAXWindowDeminiaturizedNotification] {
                    _ = AXObserverAddNotification(observer, element, name as CFString, nil)
                }
            }
        }
        return .init(observer: observer, elements: [app] + windows)
    }
}
