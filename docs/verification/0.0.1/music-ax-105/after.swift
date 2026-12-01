// Own-window-only, no input, no existing application/profile access. Self-exits at 3s.
// Actual a44 LyricGlyphText/Domain/PlaybackClock are compiled beside this fixture.
import AppKit
import SwiftUI
import ApplicationServices
import CryptoKit
import Darwin

public enum LyricPanelLayout {
    static func lineHeight(for fontSize: CGFloat) -> CGFloat { fontSize >= 22 ? 29 : fontSize <= 18 ? 25 : 27 }
}
public enum LyricPalette {
    public static func primary(dark: Bool) -> NSColor { .labelColor }
    public static func secondary(dark: Bool) -> NSColor { .secondaryLabelColor }
}

@MainActor private struct ProbePanel: View {
    @State private var controls = false
    let cue = LyricDomain.Cue(id: "owned-cue", text: "♪", sourceStartMS: nil, sourceEndMS: nil,
                             tokens: [], linkedCueID: nil, agentID: nil)
    var body: some View {
        GeometryReader { _ in
            ZStack {
                Color(nsColor: .windowBackgroundColor)
                VStack(spacing: 11) {
                    context(16); context(20)
                    ZStack {
                        LyricGlyphText(cue: cue, anchor: nil, sourceAdvanceMS: 0, userAdvanceMS: 0,
                                       tokenHighlight: false, animate: false, fontSize: 20, dark: false, browse: { _ in })
                            .id(cue.id).transition(.identity)
                    }.frame(maxWidth: .infinity).frame(height: 27).clipped()
                    context(20); context(16)
                }
                .padding(.horizontal, 14).padding(.vertical, 12)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                if controls { VStack(spacing: 0) {
                    HStack { Rectangle().fill(.gray).frame(width: 34, height: 34).accessibilityHidden(true)
                        Text("Owned diagnostic").frame(maxWidth: .infinity) }.frame(height: 34)
                    Spacer(minLength: 0)
                    HStack(spacing: 18) {
                        button("backward.end.fill", id: "owned-previous")
                        button("play.fill", id: "owned-play")
                        button("forward.end.fill", id: "owned-next")
                    }.frame(maxWidth: .infinity)
                    Text("0:00 — 3:00").font(.system(size: 11)).padding(.top, 5)
                }.padding(.horizontal, 14).padding(.vertical, 12) }
            }
            .clipShape(RoundedRectangle(cornerRadius: 18))
            .contentShape(RoundedRectangle(cornerRadius: 18))
            .onHover { _ in }
            .task { try? await Task.sleep(for: .milliseconds(600)); controls = true }
        }
    }
    func context(_ height: CGFloat) -> some View {
        Text("Owned context").frame(maxWidth: .infinity).frame(height: height)
            .clipped().opacity(0).allowsHitTesting(false).accessibilityHidden(true)
    }
    func button(_ symbol: String, id: String) -> some View {
        Button {} label: {
            Image(systemName: symbol).font(.system(size: 16, weight: .medium))
                .frame(width: 30, height: 30).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(id).accessibilityIdentifier(id)
    }
}

@MainActor private struct ProbeContainer: View {
    var body: some View {
        GeometryReader { geometry in
            ScrollView(.vertical) {
                ZStack(alignment: .topLeading) {
                    Text("Owned tray").frame(width: 240, height: 52)
                    GeometryReader { card in
                        ScrollView(.vertical) {
                            ProbePanel().frame(maxWidth: .infinity, maxHeight: .infinity)
                                .frame(height: max(card.size.height, 192)).overlayScrollbars()
                        }.scrollDisabled(card.size.height >= 192).scrollIndicators(.hidden)
                    }.accessibilityIdentifier("nearpane-lyrics-card")
                        .frame(width: 240, height: 192, alignment: .topLeading)
                        .clipped().offset(y: 60).accessibilitySortPriority(-60)
                }.frame(width: 240, height: 252, alignment: .topLeading).overlayScrollbars()
            }.scrollIndicators(.hidden).accessibilityIdentifier("sidebar-module-scroll")
                .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
                .clipped().contentShape(Rectangle())
                .simultaneousGesture(SpatialTapGesture().onEnded { _ in })
        }
    }
}

@MainActor private enum ReadAX {
    static func attr(_ node: AXUIElement, _ key: String) -> CFTypeRef? {
        var result: CFTypeRef?
        return AXUIElementCopyAttributeValue(node, key as CFString, &result) == .success ? result : nil
    }
    static func text(_ node: AXUIElement, _ key: String) -> String { attr(node, key) as? String ?? "" }
    static func frame(_ node: AXUIElement) -> CGRect? {
        guard let p = attr(node, kAXPositionAttribute), let s = attr(node, kAXSizeAttribute),
              CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero, size = CGSize.zero
        guard AXValueGetValue(p as! AXValue, .cgPoint, &point), AXValueGetValue(s as! AXValue, .cgSize, &size) else { return nil }
        return CGRect(origin: point, size: size)
    }
    static func summary(_ node: AXUIElement) -> [String: Any] {
        var pid: pid_t = 0; _ = AXUIElementGetPid(node, &pid)
        let description = text(node, kAXDescriptionAttribute)
        return ["pid": pid, "role": text(node, kAXRoleAttribute), "id": text(node, kAXIdentifierAttribute),
                "frame": frame(node).map(numbers) as Any? ?? NSNull(),
                "valueSHA256": SHA256.hash(data: Data(text(node, kAXValueAttribute).utf8)).map { String(format: "%02x", $0) }.joined(),
                "descriptionSHA256": SHA256.hash(data: Data(description.utf8)).map { String(format: "%02x", $0) }.joined()]
    }
    static func observe(parent: pid_t) {
        // The observer is only a child of its own fixture executable.
        var parentPath = [UInt8](repeating: 0, count: Int(MAXPATHLEN) * 4)
        let pathSize = proc_pidpath(parent, &parentPath, UInt32(parentPath.count))
        guard parent == getppid(), pathSize > 0,
              URL(fileURLWithPath: String(decoding: parentPath.prefix { $0 != 0 }, as: UTF8.self)).resolvingSymlinksInPath()
                == URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath() else { exit(2) }
        let app = AXUIElementCreateApplication(parent)
        _ = AXUIElementSetMessagingTimeout(app, 0.25)
        var seen = Set<AXUIElement>(), nodes: [AXUIElement] = []
        func walk(_ node: AXUIElement, depth: Int) {
            guard depth < 20, seen.count < 200, seen.insert(node).inserted else { return }
            var pid: pid_t = 0
            guard AXUIElementGetPid(node, &pid) == .success, pid == parent else { return }
            nodes.append(node)
            for child in attr(node, kAXChildrenAttribute) as? [AXUIElement] ?? [] { walk(child, depth: depth + 1) }
        }
        for window in attr(app, kAXWindowsAttribute) as? [AXUIElement] ?? [] { walk(window, depth: 0) }
        let system = AXUIElementCreateSystemWide()
        _ = AXUIElementSetMessagingTimeout(system, 0.25)
        var hits: [[String: Any]] = []
        for control in nodes where text(control, kAXIdentifierAttribute).hasPrefix("owned-")
            && text(control, kAXRoleAttribute) == kAXButtonRole {
            guard let rect = frame(control) else { continue }
            var hit: AXUIElement?
            let status = AXUIElementCopyElementAtPosition(system, Float(rect.midX), Float(rect.midY), &hit)
            var chain: [[String: Any]] = [], matches = false, current = hit
            for _ in 0..<12 {
                guard let node = current else { break }
                var pid: pid_t = 0; _ = AXUIElementGetPid(node, &pid)
                guard pid == parent else { chain.append(["foreignPID": pid]); break }
                matches = matches || CFEqual(node, control)
                chain.append(summary(node))
                current = attr(node, kAXParentAttribute) as! AXUIElement?
            }
            hits.append(["control": summary(control), "systemHitStatus": status.rawValue,
                         "matchesSelectedControl": matches, "chain": chain])
        }
        output(["phase": "externalAX", "trusted": AXIsProcessTrusted(), "nodes": nodes.map(summary), "hits": hits])
    }
}

private func numbers(_ rect: CGRect) -> [Double] { [rect.minX, rect.minY, rect.width, rect.height].map(Double.init) }
private func output(_ object: [String: Any]) {
    if let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) {
        FileHandle.standardOutput.write(data + Data("\n".utf8))
    }
}

@MainActor private final class Owner: NSObject {
    private var window: NSPanel?
    private var observer: Process?
    func run() {
        let app = NSApplication.shared
        _ = app.setActivationPolicy(.accessory)
        guard let screen = NSScreen.main else { return }
        let rect = CGRect(x: screen.visibleFrame.minX + 80, y: screen.visibleFrame.minY + 80, width: 240, height: 252)
        let panel = NSPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .floating; panel.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: ProbeContainer())
        panel.contentView = host; panel.setFrame(rect, display: true); self.window = panel
        panel.orderFrontRegardless()
        _ = Timer.scheduledTimer(timeInterval: 0.12, target: self, selector: #selector(record), userInfo: nil, repeats: false)
        _ = Timer.scheduledTimer(timeInterval: 1.2, target: self, selector: #selector(record), userInfo: nil, repeats: false)
        _ = Timer.scheduledTimer(timeInterval: 3, target: self, selector: #selector(finish), userInfo: nil, repeats: false)
        app.run()
    }
    @objc private func record() {
        guard let window, let root = window.contentView else { return }
        root.layoutSubtreeIfNeeded()
        var records: [[String: Any]] = []
        func visit(_ view: NSView, depth: Int) {
            guard depth < 20 else { return }
            if view is LyricGlyphView {
                let visible = view.bounds.intersection(view.visibleRect)
                records.append(["class": String(describing: type(of: view)), "frame": numbers(view.frame),
                    "bounds": numbers(view.bounds), "visibleRect": numbers(view.visibleRect),
                    "actualScreenRect": numbers(window.convertToScreen(view.convert(visible, to: nil))),
                    "accessibilityFrame": numbers(view.accessibilityFrame()),
                    "accessibilityParentClass": String(describing: view.accessibilityParent().map { type(of: $0) }),
                    "accessibilityLabelSHA256": SHA256.hash(data: Data((view.accessibilityLabel() ?? "").utf8)).map { String(format: "%02x", $0) }.joined()])
            }
            for child in view.subviews { visit(child, depth: depth + 1) }
        }
        visit(root, depth: 0)
        output(["phase": "native", "pid": getpid(), "windowID": window.windowNumber,
                "windowFrame": numbers(window.frame), "views": records])
        let child = Process(); child.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
        child.arguments = ["--observe-own-parent", String(getpid())]
        do { try child.run(); observer = child } catch { output(["phase": "observer-start-failed"]) }
    }
    @objc private func finish() {
        if let observer, observer.isRunning { observer.terminate() }
        window?.orderOut(nil); window?.close(); window = nil
        output(["phase": "owner-finished", "pid": getpid()])
        NSApplication.shared.terminate(nil)
    }
}

@main @MainActor struct OwnedLyricAXProbe {
    static func main() {
        if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--observe-own-parent",
           let parent = Int32(CommandLine.arguments[2]) { ReadAX.observe(parent: parent); return }
        guard CommandLine.arguments.count == 1 else { exit(2) }
        let owner = Owner(); withExtendedLifetime(owner) { owner.run() }
    }
}
