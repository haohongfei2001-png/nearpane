import AppKit
import SwiftUI
@MainActor final class ProbeModel: ObservableObject {
    @Published var shown = false
    @Published var query = ""
    var assignedFocus = false
}
struct Paper: NSViewRepresentable {
    func makeNSView(context: Context) -> NSTextView {
        let v = NSTextView(); v.string = "freshbaseanchor"; v.isRichText = false
        v.setAccessibilityIdentifier("probe-paper"); return v
    }
    func updateNSView(_ v: NSTextView, context: Context) {}
}
struct ProbeView: View {
    @ObservedObject var model: ProbeModel
    @FocusState var focused: Bool
    var body: some View {
        VStack {
            if model.shown {
                TextField("Search probe", text: $model.query)
                    .focused($focused)
                    .onAppear { focused = true; model.assignedFocus = focused }
                    .onDisappear { focused = false }
            }
            Paper()
        }.frame(width: 600, height: 300)
    }
}
@MainActor final class Panel: NSPanel { override var canBecomeKey: Bool { true } }
@MainActor final class Delegate: NSObject, NSApplicationDelegate {
    let model = ProbeModel()
    var panel: Panel!
    var host: NSHostingView<ProbeView>!
    func views(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(views) }
    func applicationDidFinishLaunching(_ note: Notification) {
        host = NSHostingView(rootView: ProbeView(model: model))
        host.frame = NSRect(x:0,y:0,width:600,height:300)
        panel = Panel(contentRect:NSRect(x:-10000,y:-10000,width:600,height:300),
                      styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        panel.isReleasedWhenClosed = false; panel.contentView = host
        panel.makeKeyAndOrderFront(nil)
        Task { @MainActor in
            var observations:[[String:Any]] = []
            for activate in [false,true] {
                if activate { NSApp.activate(ignoringOtherApps:true) }
                try? await Task.sleep(for:.milliseconds(150))
                guard let paper = views(host).compactMap({$0 as? NSTextView}).first(where:{$0.accessibilityIdentifier()=="probe-paper"}) else { fatalError("no paper") }
                _ = panel.makeFirstResponder(paper)
                model.shown = true
                try? await Task.sleep(for:.milliseconds(200))
                let field = views(host).compactMap({$0 as? NSTextField}).first
                observations.append(["activationRequested":activate,"applicationActive":NSApp.isActive,
                    "applicationRunning":NSApp.isRunning,"windowKey":panel.isKeyWindow,
                    "applicationKeyWindow":NSApp.keyWindow === panel,
                    "focusStateReadback":model.assignedFocus,"fieldExists":field != nil,
                    "fieldFocused":field?.currentEditor() != nil && field?.currentEditor() === panel.firstResponder,
                    "documentFocused":panel.firstResponder === paper])
                model.shown = false
                try? await Task.sleep(for:.milliseconds(100))
            }
            let data=try! JSONSerialization.data(withJSONObject:observations,options:[.sortedKeys])
            print("FOCUS_LIFECYCLE "+String(data:data,encoding:.utf8)!)
            panel.close(); NSApp.terminate(nil)
        }
    }
}
@main struct Main {
    @MainActor static func main() {
        let app=NSApplication.shared;app.setActivationPolicy(.accessory)
        let delegate=Delegate(); app.delegate=delegate
        withExtendedLifetime(delegate){app.run()}
    }
}
