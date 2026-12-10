import AppKit
import SwiftUI

func emit(_ value: [String: Any]) {
    let data = (try? JSONSerialization.data(withJSONObject: value)) ?? Data()
    FileHandle.standardOutput.write(data)
    FileHandle.standardOutput.write(Data([10]))
}

final class StateModel: ObservableObject { @Published var expanded = false }
struct DisclosureView: View {
    @ObservedObject var model: StateModel
    var body: some View {
        DisclosureGroup(isExpanded: $model.expanded) {
            Text("SwiftUI body").accessibilityIdentifier("qa-swift-body")
        } label: {
            Text("SwiftUI group").accessibilityIdentifier("qa-swift-disclosure")
        }
        .onChange(of: model.expanded) { _, value in emit(["kind": "swift", "open": value]) }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
    }
}

struct GroupedDisclosureView: View {
    let model: StateModel
    var body: some View {
        Form { Section { VStack(alignment: .leading, spacing: 10) { DisclosureView(model: model) } } }
            .formStyle(.grouped).toggleStyle(.switch).controlSize(.small)
    }
}
final class Host: NSObject, NSApplicationDelegate {
    var window: NSWindow!
    var contentLabel: NSTextField!
    func applicationDidFinishLaunching(_ notification: Notification) {
        guard CommandLine.arguments.count == 2, let did = UInt32(CommandLine.arguments[1]),
              let screen = NSScreen.screens.first(where: { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == did && $0.localizedName == "Nearpane controlled colour display" }),
              did != CGMainDisplayID(), CGDisplayIsInMirrorSet(did) == 0 else { NSApp.terminate(nil); return }
        let frame = NSRect(x: screen.frame.origin.x + 55, y: screen.frame.origin.y + 55, width: 500, height: 320)
        window = NSWindow(contentRect: frame, styleMask: [.titled,.closable], backing: .buffered, defer: false, screen: screen)
        window.setFrameOrigin(frame.origin)
        window.title = "Native disclosure comparison"
        window.setAccessibilityIdentifier("qa-control-window")
        let view = NSView(frame: NSRect(origin:.zero, size:frame.size))
        let native = NSButton(frame: NSRect(x:24,y:251,width:29,height:25))
        native.setButtonType(.onOff)
        native.bezelStyle = .disclosure
        native.title = ""
        native.setAccessibilityLabel("Native group")
        native.setAccessibilityIdentifier("qa-native-disclosure")
        native.target = self
        native.action = #selector(didToggle(_:))
        view.addSubview(native)
        let title = NSTextField(labelWithString: "AppKit group")
        title.frame = NSRect(x:61,y:250,width:180,height:23)
        view.addSubview(title)
        contentLabel=NSTextField(labelWithString:"AppKit body")
        contentLabel.setAccessibilityIdentifier("qa-native-body")
        contentLabel.frame=NSRect(x:68,y:210,width:200,height:23)
        contentLabel.isHidden=true;view.addSubview(contentLabel)
        let child=NSHostingView(rootView:GroupedDisclosureView(model: StateModel()));child.frame=NSRect(x:18,y:24,width:400,height:150)
        view.addSubview(child);window.contentView=view
        window.orderFrontRegardless()
        emit(["kind":"ready","pid":ProcessInfo.processInfo.processIdentifier,"window":window.windowNumber,"display":did])
    }
    @objc func didToggle(_ sender: NSButton) { let open = sender.state == .on; contentLabel.isHidden = !open; emit(["kind":"native","open":open]) }
}
let app=NSApplication.shared
let host=Host()
app.setActivationPolicy(.accessory)
app.delegate=host
app.run()
