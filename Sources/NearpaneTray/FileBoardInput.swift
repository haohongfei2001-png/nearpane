import AppKit
import CoreFoundation
import SwiftUI

/// The visible projection belongs to this board's gesture, not to the store.
/// New files keep being saved while the pressed cell stays in its original row.
struct FileBoardProjection {
    let files: [SavedTrayFile]
    let revision: UInt64
    let leadingSpace: Bool
    let rowCount: Int
    let hasOnlyHistory: Bool
    let feedbackHeight: Double
    let showingImportProgress: Bool
    let feedback: String?
}

/// AppKit owns one mouse sequence and the native drag completion. No global
/// pointer monitor or delayed synthetic click is needed to keep that identity.
struct FileBoardInput: NSViewRepresentable {
    let file: SavedTrayFile
    let module: FileTrayModule
    let session: FileBoardSession
    let projection: FileBoardProjection
    let onContentUse: () -> Void
    let onPreview: () -> Void

    func makeNSView(context: Context) -> HitView { HitView() }
    func updateNSView(_ view: HitView, context: Context) {
        view.configure(file: file, module: module, session: session, projection: projection,
                       onContentUse: onContentUse, onPreview: onPreview)
        view.setAccessibilityElement(false)
    }
    static func dismantleNSView(_ view: HitView, coordinator: ()) { view.detach() }

    final class HitView: NSView, NSDraggingSource {
        private(set) var file: SavedTrayFile?
        private weak var module: FileTrayModule?
        private var session: FileBoardSession?
        private var projection: FileBoardProjection?
        private var onContentUse: (() -> Void)?
        private var onPreview: (() -> Void)?
        private weak var gestureWindow: NSWindow?
        private struct Press {
            let key: UUID
            let file: SavedTrayFile
            let session: FileBoardSession
            let point: CGPoint
            let canActivate: Bool
            let releases: UInt32
        }
        private var press: Press?
        private var drag: (key: UUID, session: FileBoardSession)?
        private var draggingLifetime: HitView?
        private var draggingPreview: NSImage?
        private var localRelease: Any?
        private var pressVisibilityObserver: CFRunLoopObserver?
        private var pressObservers: [NSObjectProtocol] = []
        var isHoldingPointer: Bool { press != nil }
        var isDragging: Bool { drag != nil }

        var mouseReleaseCount: () -> UInt32 = {
            CGEventSource.counterForEventType(.combinedSessionState, eventType: .leftMouseUp)
        }
        func configure(file: SavedTrayFile, module: FileTrayModule, session: FileBoardSession,
                       projection: FileBoardProjection, onContentUse: @escaping () -> Void,
                       onPreview: @escaping () -> Void) {
            // Quartz can count mouse-up before AppKit delivers that event.
            // A concurrent inventory/layout update must not consume a valid
            // pending click. Its mouseUp handler/local monitor owns release.
            if self.file != file || self.module !== module || self.session !== session || !module.active {
                cancelPress()
            }
            self.file = file; self.module = module; self.session = session
            self.projection = projection; self.onContentUse = onContentUse
            self.onPreview = onPreview
        }

        override var needsPanelToBecomeKey: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) {
            cancelPress()
            if event.modifierFlags.contains(.control) { showContextMenu(event); return }
            guard let file, let module, module.active, let session, let projection,
                  let window, window.isVisible, !bounds.isEmpty,
                  bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
            let key = UUID()
            press = Press(key: key, file: file, session: session,
                          point: window.convertPoint(toScreen: event.locationInWindow),
                          canActivate: module.attachmentProgress[file.id] == nil, releases: mouseReleaseCount())
            gestureWindow = window
            session.beginInteraction(key, projection: projection)
            observeEndOfPress(key, in: window)
            onContentUse?()
            needsDisplay = true
        }

        override func mouseUp(with event: NSEvent) {
            guard let held = press else { return }
            let count = mouseReleaseCount()
            let clicked = held.canActivate && window === gestureWindow
                && held.session.interaction?.key == held.key
                && window?.isVisible == true && !isHiddenOrHasHiddenAncestor
                && bounds.contains(convert(event.locationInWindow, from: nil))
                && (count == held.releases || count == held.releases &+ 1)
            press = nil; gestureWindow = nil; needsDisplay = true
            stopObservingPress()
            if clicked, let module, module.attachmentProgress[held.file.id] == nil,
               module.usableCopy(held.file) != nil {
                module.attach(held.file, eventUptime: event.timestamp)
            }
            release(held.key, in: held.session)
        }

        override func mouseDragged(with event: NSEvent) {
            guard let held = press, let module, module.active, let window, window === gestureWindow,
                  held.session.interaction?.key == held.key,
                  window.isVisible, !bounds.isEmpty, !isHiddenOrHasHiddenAncestor else { cancelPress(); return }
            let point = window.convertPoint(toScreen: event.locationInWindow)
            // A queued sub-threshold motion is still a click, even if Quartz
            // has already counted the mouseUp waiting behind it in AppKit.
            guard hypot(point.x - held.point.x, point.y - held.point.y) >= 4 else { return }
            // Crossing the threshold consumes the click even if the source
            // disappears before AppKit can admit the drag.
            press = nil; gestureWindow = nil; needsDisplay = true
            stopObservingPress()
            guard held.releases == mouseReleaseCount(), module.usableCopy(held.file) != nil else {
                release(held.key, in: held.session); return
            }
            let writer = FileBoardPasteboardWriter(file: held.file, root: module.savedFilesDirectory)
            let item = NSDraggingItem(pasteboardWriter: writer)
            let preview = dragPreview(for: held.file)
            item.setDraggingFrame(bounds, contents: preview)
            drag = (held.key, held.session)
            draggingPreview = preview
            draggingLifetime = self
            beginDraggingSession(with: [item], event: event, source: self)
        }

        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
            .copy
        }
        func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
            guard let ended = drag else { return }
            drag = nil
            draggingPreview = nil
            draggingLifetime = nil
            // A drop or a cancelled drag never dispatches the click action.
            release(ended.key, in: ended.session)
        }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if window !== newWindow { cancelPress() }
            super.viewWillMove(toWindow: newWindow)
        }
        override func viewDidHide() { cancelPress(); super.viewDidHide() }
        override func cancelOperation(_ sender: Any?) { cancelPress() }

        override func rightMouseDown(with event: NSEvent) { cancelPress(); showContextMenu(event) }
        private func showContextMenu(_ event: NSEvent) {
            guard let menu = menu(for: event) else { return }
            NSMenu.popUpContextMenu(menu, with: event, for: self)
        }
        override func menu(for event: NSEvent) -> NSMenu? {
            guard let file, let module, let preview = onPreview else { return nil }
            let menu = NSMenu()
            menu.autoenablesItems = false
            menu.addItem(FileBoardMenuItem("快速查看保存副本") { [weak module] in
                guard module?.usableCopy(file) != nil else { return }
                preview()
            })
            if let progress = module.attachmentProgress[file.id], progress.canCancel {
                menu.addItem(FileBoardMenuItem("取消此次附加") { [weak module] in
                    module?.cancelAttachment(file, expecting: progress)
                })
            }
            return menu
        }

        func detach() {
            cancelPress()
            onContentUse = nil
            onPreview = nil
            // An admitted drag retains its source until AppKit finishes it.
        }
        private func cancelPress() {
            let held = press
            press = nil; gestureWindow = nil; needsDisplay = true
            stopObservingPress()
            if let held { release(held.key, in: held.session) }
        }
        private func release(_ key: UUID, in session: FileBoardSession) {
            // View removal can happen during a SwiftUI update. Retire only this
            // gesture on the next presentation turn, never a newer mouse-down.
            DispatchQueue.main.async { session.endInteraction(key) }
        }

        private func observeEndOfPress(_ key: UUID, in window: NSWindow) {
            // Observe only this application's in-flight press. A mouse-up
            // delivered to another local responder still releases the board;
            // the native mouseUp handler gets its normal chance to activate.
            localRelease = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) { [weak self] event in
                DispatchQueue.main.async {
                    if self?.press?.key == key { self?.cancelPress() }
                }
                return event
            }
            let center = NotificationCenter.default
            pressObservers.append(center.addObserver(forName: NSWindow.didChangeOcclusionStateNotification,
                object: window, queue: .main) { [weak self, weak window] _ in
                MainActor.assumeIsolated {
                    self?.retireAbandonedPress(key, in: window)
                }
            })
            // A window can already be occluded when orderOut removes it from
            // the screen list; that need not change its occlusion state at all.
            // Reconcile actual visibility at the end of active run-loop turns
            // only while this press exists. No timer wakes an idle run loop, no
            // global pointer state is sampled, and a queued mouseUp can still
            // be delivered normally when the board remains visible.
            if let observer = CFRunLoopObserverCreateWithHandler(kCFAllocatorDefault,
                CFRunLoopActivity.beforeWaiting.rawValue, true, 0, { [weak self, weak window] observer, _ in
                    MainActor.assumeIsolated {
                        guard let self else { CFRunLoopObserverInvalidate(observer); return }
                        self.retireAbandonedPress(key, in: window)
                    }
                }) {
                pressVisibilityObserver = observer
                CFRunLoopAddObserver(CFRunLoopGetMain(), observer, CFRunLoopMode.commonModes)
            }
            pressObservers.append(center.addObserver(forName: NSApplication.didResignActiveNotification,
                object: NSApp, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.cancelPress() }
            })
        }
        private func retireAbandonedPress(_ key: UUID, in window: NSWindow?) {
            guard let held = press, held.key == key else { return }
            if window?.isVisible != true || self.window !== window || isHiddenOrHasHiddenAncestor
                || held.session.interaction?.key != key {
                cancelPress()
            }
        }

        private func stopObservingPress() {
            if let pressVisibilityObserver {
                CFRunLoopObserverInvalidate(pressVisibilityObserver)
                self.pressVisibilityObserver = nil
            }
            if let localRelease { NSEvent.removeMonitor(localRelease); self.localRelease = nil }
            let center = NotificationCenter.default
            pressObservers.forEach { center.removeObserver($0) }
            pressObservers.removeAll()
        }

        override func draw(_ dirtyRect: NSRect) {
            super.draw(dirtyRect)
            guard press != nil else { return }
            NSColor.labelColor.withAlphaComponent(0.08).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 5, yRadius: 5).fill()
        }
        private func dragPreview(for file: SavedTrayFile) -> NSImage {
            let image = NSImage(size: bounds.size)
            image.lockFocus()
            NSImage(systemSymbolName: "doc", accessibilityDescription: nil)?.draw(in:
                CGRect(x: bounds.midX - 14, y: bounds.maxY - 30, width: 28, height: 28))
            let style = NSMutableParagraphStyle()
            style.alignment = .center; style.lineBreakMode = .byTruncatingMiddle
            (file.url.lastPathComponent as NSString).draw(in:
                CGRect(x: 2, y: 4, width: max(1, bounds.width - 4), height: 18), withAttributes:
                    [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.labelColor, .paragraphStyle: style])
            image.unlockFocus()
            return image
        }
    }
}

/// Match the existing file export: provide the owned URL only when the receiver
/// asks, rechecking this saved copy rather than returning an import source.
final class FileBoardPasteboardWriter: NSObject, NSPasteboardWriting {
    let file: SavedTrayFile
    let root: URL
    init(file: SavedTrayFile, root: URL) { self.file = file; self.root = root; super.init() }
    func writableTypes(for pasteboard: NSPasteboard) -> [NSPasteboard.PasteboardType] { [.fileURL] }
    func writingOptions(forType type: NSPasteboard.PasteboardType, pasteboard: NSPasteboard) -> NSPasteboard.WritingOptions {
        .promised
    }
    func pasteboardPropertyList(forType type: NSPasteboard.PasteboardType) -> Any? {
        guard type == .fileURL, let url = try? FileQuickLookSession.ownedURL(file, root: root) else { return nil }
        return (url as NSURL).pasteboardPropertyList(forType: type)
    }
}

@MainActor private final class FileBoardMenuItem: NSMenuItem {
    private let handler: () -> Void
    init(_ title: String, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(invoke), keyEquivalent: "")
        target = self
    }
    required init(coder: NSCoder) { fatalError("init(coder:) is unavailable") }
    @objc private func invoke() { handler() }
}
