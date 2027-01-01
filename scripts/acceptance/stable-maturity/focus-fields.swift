import AppKit

// Two local editors in one document. No network, audio or persistence.
let app = NSApplication.shared
app.setActivationPolicy(.regular)
let window = NSWindow(contentRect: NSRect(x: 85, y: 260, width: 385, height: 200),
                      styleMask: [.titled, .closable], backing: .buffered, defer: false)
window.title = "Nearpane insertion test"
var fields: [NSTextView] = []
for (i, name) in ["field-A", "field-B"].enumerated() {
    let field = NSTextView(frame: NSRect(x: 15, y: 105 - i * 90, width: 350, height: 75))
    field.isRichText = false
    field.string = "untouched-" + name
    field.setAccessibilityIdentifier(name)
    window.contentView!.addSubview(field)
    fields.append(field)
}
window.makeKeyAndOrderFront(nil)
app.activate(ignoringOtherApps: true)
window.makeFirstResponder(fields[0])
app.run()
