#if canImport(AppKit)
import AppKit
import SwiftUI

/// Template paths from the approved 0.0.20 study (77747a5). AppKit decodes
/// each variant once. No bundle lookup, network access or font substitution.
public struct WorkbenchGlyph: View {
    public enum Kind: String, CaseIterable, Sendable {
        case about, basic, dot, look, modules, music, note, privacy, region, screen, settings, shots, side, storage, todo, voice, window
        public static func module(_ id: String) -> Self? {
            switch id {
            case DualSurfacePolicy.dot: .dot
            case BuiltinCatalog.memo: .note
            case BuiltinCatalog.screenshots: .shots
            case BuiltinCatalog.lyrics: .music
            case BuiltinCatalog.tasks: .todo
            case BuiltinCatalog.voice: .voice
            default: nil
            }
        }
    }

    let kind: Kind?
    let selected: Bool
    let size: CGFloat
    let fallback: String
    public init(_ kind: Kind?, size: CGFloat = 24, selected: Bool = false, fallback: String = "square") {
        self.kind = kind
        self.size = size
        self.selected = selected
        self.fallback = fallback
    }

    public var body: some View {
        Group {
            if kind == .shots || kind == .voice || kind == .dot {
                SidebarMark(kind, selected: selected, accent: .primary, hovered: false).artwork
                    .frame(width: 24, height: 24).scaleEffect(size / 24)
            } else if let kind, let template = Self.template(kind, size: size, selected: selected) {
                Image(nsImage: template).renderingMode(.template).resizable()
            } else {
                Image(systemName: fallback).font(.system(size: size * 0.78))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private static var cache: [String: NSImage] = [:]
    public static func template(_ kind: Kind, size: CGFloat, selected: Bool) -> NSImage? {
        let style = selected && paths[kind.rawValue + "-selected"] != nil ? "selected" : (size <= 20 ? "small" : "regular")
        let key = kind.rawValue + "-" + style
        if let image = cache[key] { return image }
        guard let path = paths[key] else { return nil }
        let svg = #"<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24">"# + path + "</svg>"
        guard let image = NSImage(data: Data(svg.utf8)) else { return nil }
        image.isTemplate = true
        cache[key] = image
        return image
    }

    private static let paths: [String: String] = [
        "voice-regular": #"<g fill="none" stroke="currentColor" stroke-width="1.57" stroke-linecap="round"><rect x="8.45" y="2.25" width="7.1" height="12.1" rx="3.55"/><path d="M5.05 10.05v.82a6.95 6.95 0 0 0 13.9 0v-.82M12 17.93v3.6M8.83 21.53h6.34"/></g>"#,
        "voice-small": #"<g fill="none" stroke="currentColor" stroke-width="1.82" stroke-linecap="round"><rect x="8.55" y="2.35" width="6.9" height="11.8" rx="3.45"/><path d="M5 10v.9a7 7 0 0 0 14 0V10M12 18v3.5M9 21.5h6"/></g>"#,
        "voice-selected": #"<rect x="7.97" y="1.7" width="8.06" height="13.06" rx="4.03" fill="currentColor"/><path d="M4.87 10.02v.9a7.13 7.13 0 0 0 14.26 0v-.9M12 18.1v3.35M8.9 21.45h6.2" stroke="currentColor" stroke-width="1.88" stroke-linecap="round" fill="none"/>"#,
        "about-regular": ##"<g fill="none" stroke="#000000" stroke-width="1.57" stroke-linecap="round" stroke-linejoin="round"><circle cx="12" cy="12" r="9.32" fill="none"/><circle cx="12" cy="7.87" r="0.38" fill="#000000"/><path d="M11 11.63h1.15v4.84h1.15"/></g>"##,
        "about-small": ##"<g fill="none" stroke="#000000" stroke-width="1.82" stroke-linecap="round" stroke-linejoin="round"><circle cx="12" cy="12" r="9.32" fill="none"/><circle cx="12" cy="7.87" r="0.38" fill="#000000"/><path d="M11 11.63h1.15v4.84h1.15"/></g>"##,
        "basic-regular": ##"<g fill="none" stroke="#000000" stroke-width="1.57" stroke-linecap="round" stroke-linejoin="round"><path d="M2.8 7.25h9.4m4.8 0h4.2M2.8 16.75H7m4.8 0h9.4"/><circle cx="14.6" cy="7.25" r="2.36" fill="none"/><circle cx="9.4" cy="16.75" r="2.36" fill="none"/></g>"##,
        "basic-small": ##"<g fill="none" stroke="#000000" stroke-width="1.82" stroke-linecap="round" stroke-linejoin="round"><path d="M2.8 7.25h9.4m4.8 0h4.2M2.8 16.75H7m4.8 0h9.4"/><circle cx="14.6" cy="7.25" r="2.36" fill="none"/><circle cx="9.4" cy="16.75" r="2.36" fill="none"/></g>"##,
        "dot-regular": ##"<g fill="none" stroke="#000000" stroke-width="1.57" stroke-linecap="round" stroke-linejoin="round"><circle cx="12" cy="12" r="9.34" fill="none"/><circle cx="7.6" cy="12" r="0.46" fill="#000000"/><circle cx="12" cy="12" r="0.46" fill="#000000"/><circle cx="16.4" cy="12" r="0.46" fill="#000000"/></g>"##,
        "dot-selected": ##"<path fill="#000000" fill-rule="evenodd" d="M12 1.91a10.09 10.09 0 1 1 0 20.18 10.09 10.09 0 1 1 0-20.18ZM7.38 10.64a1.36 1.36 0 1 1 0 2.72 1.36 1.36 0 1 1 0-2.72ZM12 10.64a1.36 1.36 0 1 1 0 2.72 1.36 1.36 0 1 1 0-2.72ZM16.62 10.64a1.36 1.36 0 1 1 0 2.72 1.36 1.36 0 1 1 0-2.72Z"/>"##,
        "dot-small": ##"<g fill="none" stroke="#000000" stroke-width="1.82" stroke-linecap="round" stroke-linejoin="round"><circle cx="12" cy="12" r="9.34" fill="none"/><circle cx="7.6" cy="12" r="0.46" fill="#000000"/><circle cx="12" cy="12" r="0.46" fill="#000000"/><circle cx="16.4" cy="12" r="0.46" fill="#000000"/></g>"##,
        "look-regular": ##"<g fill="none" stroke="#000000" stroke-width="1.57" stroke-linecap="round" stroke-linejoin="round"><circle cx="12" cy="12" r="9.3" fill="none"/><path fill="#000000" d="M12 2.7v18.6m.12-18.4a9.1 9.1 0 0 1 0 18.2Z"/></g>"##,
        "look-small": ##"<g fill="none" stroke="#000000" stroke-width="1.82" stroke-linecap="round" stroke-linejoin="round"><circle cx="12" cy="12" r="9.3" fill="none"/><path fill="#000000" d="M12 2.7v18.6m.12-18.4a9.1 9.1 0 0 1 0 18.2Z"/></g>"##,
        "modules-regular": ##"<g fill="none" stroke="#000000" stroke-width="1.57" stroke-linecap="round" stroke-linejoin="round"><rect x="2.8" y="2.8" width="7.14" height="7.14" rx="2.07"/><rect x="2.8" y="14.06" width="7.14" height="7.14" rx="2.07"/><rect x="14.06" y="14.06" width="7.14" height="7.14" rx="2.07"/><path d="M14.28 6.35h6.83m-3.41-3.43v6.86"/></g>"##,
        "modules-selected": ##"<rect x="2.15" y="2.15" width="8.38" height="8.38" rx="2.68" fill="#000000"/><rect x="2.15" y="13.47" width="8.38" height="8.38" rx="2.68" fill="#000000"/><rect x="13.47" y="13.47" width="8.38" height="8.38" rx="2.68" fill="#000000"/><path d="M14.19 6.32h6.96m-3.48-3.48V9.8" stroke="#000000" stroke-width="2.11" stroke-linecap="round"/>"##,
        "modules-small": ##"<g fill="none" stroke="#000000" stroke-width="1.82" stroke-linecap="round" stroke-linejoin="round"><rect x="2.8" y="2.8" width="7.14" height="7.14" rx="2.07"/><rect x="2.8" y="14.06" width="7.14" height="7.14" rx="2.07"/><rect x="14.06" y="14.06" width="7.14" height="7.14" rx="2.07"/><path d="M14.28 6.35h6.83m-3.41-3.43v6.86"/></g>"##,
        "music-regular": ##"<g fill="none" stroke="#000000" stroke-width="1.57" stroke-linecap="round" stroke-linejoin="round"><path d="M9 17.99V5.86q0-.84.86-1.01L19.56 3q1.04-.22 1.04.84v11.57M9 9.11l11.56-2.24"/><ellipse cx="6.14" cy="18.41" rx="2.91" ry="2.38" transform="rotate(-19 6.14 18.41)"/><ellipse cx="17.76" cy="16.02" rx="2.91" ry="2.38" transform="rotate(-19 17.76 16.02)"/></g>"##,
        "music-selected": ##"<path fill="#000000" fill-rule="evenodd" d="M8.18 16.07V5.84q0-1.5 1.49-1.8l9.76-1.89q1.99-.37 1.99 1.59v11.89c0 2.32-2.29 3.59-4.51 3.59-1.69 0-2.93-1.01-2.93-2.56 0-2.11 1.72-3.08 3.52-3.45l1.99-.4V7.84l-9.39 1.82v8.44c0 2.22-2.39 3.62-4.52 3.62-1.64 0-2.95-1.02-2.95-2.56 0-2 1.61-3.05 3.41-3.39l2.14-.45Z"/>"##,
        "music-small": ##"<g fill="none" stroke="#000000" stroke-width="1.82" stroke-linecap="round" stroke-linejoin="round"><path d="M9 17.99V5.86q0-.84.86-1.01L19.56 3q1.04-.22 1.04.84v11.57M9 9.11l11.56-2.24"/><ellipse cx="6.14" cy="18.41" rx="2.91" ry="2.38" transform="rotate(-19 6.14 18.41)"/><ellipse cx="17.76" cy="16.02" rx="2.91" ry="2.38" transform="rotate(-19 17.76 16.02)"/></g>"##,
        "note-regular": ##"<g fill="none" stroke="#000000" stroke-width="1.57" stroke-linecap="round" stroke-linejoin="round"><path d="M17.2 2.6H6.7Q3.9 2.6 3.9 5.6v12.8q0 3 2.8 3H14q.94 0 1.58-.67l3.83-3.82c.46-.48.69-.98.69-1.65V5.6q0-3-2.9-3ZM14.3 21.3v-3.65q0-2.18 2.2-2.18h3.49M8.1 7.18h7.8M8.1 11.22h5.25"/></g>"##,
        "note-selected": ##"<path fill="#000000" fill-rule="evenodd" d="M17.15 2.05H6.85q-3.52 0-3.52 3.61v12.68q0 3.61 3.52 3.61h6.54v-4.04q0-3.2 3.2-3.2h4.08V5.66q0-3.61-3.52-3.61ZM7.4 7.19a.81.81 0 0 1 .81-.81h7.57a.81.81 0 0 1 0 1.62H8.21a.81.81 0 0 1-.81-.81ZM7.4 11.23a.81.81 0 0 1 .81-.81h5.03a.81.81 0 0 1 0 1.62H8.21a.81.81 0 0 1-.81-.81ZM14.92 21.77V18q0-1.77 1.77-1.77h3.77q-.17.52-.75 1.09l-3.69 3.7q-.58.57-1.1.75Z"/>"##,
        "note-small": ##"<g fill="none" stroke="#000000" stroke-width="1.82" stroke-linecap="round" stroke-linejoin="round"><path d="M17.2 2.6H6.7Q3.9 2.6 3.9 5.6v12.8q0 3 2.8 3H14q.94 0 1.58-.67l3.83-3.82c.46-.48.69-.98.69-1.65V5.6q0-3-2.9-3ZM14.3 21.3v-3.65q0-2.18 2.2-2.18h3.49M8.1 7.18h7.8M8.1 11.22h5.25"/></g>"##,
        "privacy-regular": ##"<g fill="none" stroke="#000000" stroke-width="1.57" stroke-linecap="round" stroke-linejoin="round"><path d="M10.64 2.82Q12 2.2 13.36 2.82L19.2 5Q20.6 5.52 20.5 7.08C20.4 14.11 18.57 18.13 13 21.16Q12 21.72 11 21.16C5.43 18.13 3.6 14.11 3.5 7.08Q3.4 5.52 4.8 5Z M9.08 11.77l2.06 2.14 4.21-4.37"/></g>"##,
        "privacy-small": ##"<g fill="none" stroke="#000000" stroke-width="1.82" stroke-linecap="round" stroke-linejoin="round"><path d="M10.64 2.82Q12 2.2 13.36 2.82L19.2 5Q20.6 5.52 20.5 7.08C20.4 14.11 18.57 18.13 13 21.16Q12 21.72 11 21.16C5.43 18.13 3.6 14.11 3.5 7.08Q3.4 5.52 4.8 5Z M9.08 11.77l2.06 2.14 4.21-4.37"/></g>"##,
        "region-regular": ##"<g fill="none" stroke="#000000" stroke-width="1.57" stroke-linecap="round" stroke-linejoin="round"><path d="M5.9 2.65v13.32q0 2.15 2.15 2.15h13.32M2.63 5.88h13.32q2.15 0 2.15 2.15v13.32"/></g>"##,
        "region-small": ##"<g fill="none" stroke="#000000" stroke-width="1.82" stroke-linecap="round" stroke-linejoin="round"><path d="M5.9 2.65v13.32q0 2.15 2.15 2.15h13.32M2.63 5.88h13.32q2.15 0 2.15 2.15v13.32"/></g>"##,
        "screen-regular": ##"<g fill="none" stroke="#000000" stroke-width="1.57" stroke-linecap="round" stroke-linejoin="round"><rect x="2.18" y="3.5" width="19.64" height="14.42" rx="3.1"/><path d="M9.2 20.91h5.6"/></g>"##,
        "screen-small": ##"<g fill="none" stroke="#000000" stroke-width="1.82" stroke-linecap="round" stroke-linejoin="round"><rect x="2.18" y="3.5" width="19.64" height="14.42" rx="3.1"/><path d="M9.2 20.91h5.6"/></g>"##,
        "settings-regular": ##"<g fill="none" stroke="#000000" stroke-width="1.49" stroke-linecap="round" stroke-linejoin="round"><path transform="rotate(0 12 12)" d="M8.94 4.61C10.37 4.03 9.54 2.14 11.13 2.14H12.87C14.46 2.14 13.63 4.03 15.06 4.61"/><path transform="rotate(45 12 12)" d="M8.94 4.61C10.37 4.03 9.54 2.14 11.13 2.14H12.87C14.46 2.14 13.63 4.03 15.06 4.61"/><path transform="rotate(90 12 12)" d="M8.94 4.61C10.37 4.03 9.54 2.14 11.13 2.14H12.87C14.46 2.14 13.63 4.03 15.06 4.61"/><path transform="rotate(135 12 12)" d="M8.94 4.61C10.37 4.03 9.54 2.14 11.13 2.14H12.87C14.46 2.14 13.63 4.03 15.06 4.61"/><path transform="rotate(180 12 12)" d="M8.94 4.61C10.37 4.03 9.54 2.14 11.13 2.14H12.87C14.46 2.14 13.63 4.03 15.06 4.61"/><path transform="rotate(225 12 12)" d="M8.94 4.61C10.37 4.03 9.54 2.14 11.13 2.14H12.87C14.46 2.14 13.63 4.03 15.06 4.61"/><path transform="rotate(270 12 12)" d="M8.94 4.61C10.37 4.03 9.54 2.14 11.13 2.14H12.87C14.46 2.14 13.63 4.03 15.06 4.61"/><path transform="rotate(315 12 12)" d="M8.94 4.61C10.37 4.03 9.54 2.14 11.13 2.14H12.87C14.46 2.14 13.63 4.03 15.06 4.61"/><circle cx="12" cy="12" r="3.3" fill="none"/></g>"##,
        "settings-small": ##"<g fill="none" stroke="#000000" stroke-width="1.74" stroke-linecap="round" stroke-linejoin="round"><path transform="rotate(0 12 12)" d="M8.94 4.61C10.37 4.03 9.54 2.14 11.13 2.14H12.87C14.46 2.14 13.63 4.03 15.06 4.61"/><path transform="rotate(45 12 12)" d="M8.94 4.61C10.37 4.03 9.54 2.14 11.13 2.14H12.87C14.46 2.14 13.63 4.03 15.06 4.61"/><path transform="rotate(90 12 12)" d="M8.94 4.61C10.37 4.03 9.54 2.14 11.13 2.14H12.87C14.46 2.14 13.63 4.03 15.06 4.61"/><path transform="rotate(135 12 12)" d="M8.94 4.61C10.37 4.03 9.54 2.14 11.13 2.14H12.87C14.46 2.14 13.63 4.03 15.06 4.61"/><path transform="rotate(180 12 12)" d="M8.94 4.61C10.37 4.03 9.54 2.14 11.13 2.14H12.87C14.46 2.14 13.63 4.03 15.06 4.61"/><path transform="rotate(225 12 12)" d="M8.94 4.61C10.37 4.03 9.54 2.14 11.13 2.14H12.87C14.46 2.14 13.63 4.03 15.06 4.61"/><path transform="rotate(270 12 12)" d="M8.94 4.61C10.37 4.03 9.54 2.14 11.13 2.14H12.87C14.46 2.14 13.63 4.03 15.06 4.61"/><path transform="rotate(315 12 12)" d="M8.94 4.61C10.37 4.03 9.54 2.14 11.13 2.14H12.87C14.46 2.14 13.63 4.03 15.06 4.61"/><circle cx="12" cy="12" r="3.3" fill="none"/></g>"##,
        "shots-regular": ##"<g fill="none" stroke="#000000" stroke-width="1.57" stroke-linecap="round" stroke-linejoin="round"><path d="M2.4 8V6.2Q2.4 3 5.6 3H8m8 0h2.4q3.2 0 3.2 3.2V8m0 8v1.8q0 3.2-3.2 3.2H16m-8 0H5.6q-3.2 0-3.2-3.2V16"/><circle cx="12" cy="12" r="4.25"/></g>"##,
        "shots-selected": ##"<g fill="none" stroke="#000000" stroke-width="2.12" stroke-linecap="round"><path d="M2.4 8V6.2Q2.4 3 5.6 3H8m8 0h2.4q3.2 0 3.2 3.2V8m0 8v1.8q0 3.2-3.2 3.2H16m-8 0H5.6q-3.2 0-3.2-3.2V16"/></g><circle cx="12" cy="12" r="4.92" fill="#000000"/>"##,
        "shots-small": ##"<g fill="none" stroke="#000000" stroke-width="1.82" stroke-linecap="round" stroke-linejoin="round"><path d="M2.4 8V6.2Q2.4 3 5.6 3H8m8 0h2.4q3.2 0 3.2 3.2V8m0 8v1.8q0 3.2-3.2 3.2H16m-8 0H5.6q-3.2 0-3.2-3.2V16"/><circle cx="12" cy="12" r="4.25"/></g>"##,
        "side-regular": ##"<g fill="none" stroke="#000000" stroke-width="1.57" stroke-linecap="round" stroke-linejoin="round"><rect x="2.35" y="3.55" width="19.3" height="16.9" rx="3.75"/><path d="M14.75 3.75v16.5M18.2 8v.1m0 3.2v.1"/></g>"##,
        "side-small": ##"<g fill="none" stroke="#000000" stroke-width="1.82" stroke-linecap="round" stroke-linejoin="round"><rect x="2.35" y="3.55" width="19.3" height="16.9" rx="3.75"/><path d="M14.75 3.75v16.5M18.2 8v.1m0 3.2v.1"/></g>"##,
        "storage-regular": ##"<g fill="none" stroke="#000000" stroke-width="1.57" stroke-linecap="round" stroke-linejoin="round"><path d="M2.7 14.9 5.16 5.72Q5.67 3.76 7.7 3.76h8.6q2.03 0 2.54 1.96L21.3 14.9M5.58 12.8h12.84q3.18 0 3.18 3.18v1.16q0 3.18-3.18 3.18H5.58q-3.18 0-3.18-3.18v-1.16q0-3.18 3.18-3.18ZM6.18 16.6h3.23"/><circle cx="17.63" cy="16.59" r="0.37" fill="#000000"/></g>"##,
        "storage-small": ##"<g fill="none" stroke="#000000" stroke-width="1.82" stroke-linecap="round" stroke-linejoin="round"><path d="M2.7 14.9 5.16 5.72Q5.67 3.76 7.7 3.76h8.6q2.03 0 2.54 1.96L21.3 14.9M5.58 12.8h12.84q3.18 0 3.18 3.18v1.16q0 3.18-3.18 3.18H5.58q-3.18 0-3.18-3.18v-1.16q0-3.18 3.18-3.18ZM6.18 16.6h3.23"/><circle cx="17.63" cy="16.59" r="0.37" fill="#000000"/></g>"##,
        "todo-regular": ##"<g fill="none" stroke="#000000" stroke-width="1.57" stroke-linecap="round" stroke-linejoin="round"><circle cx="12" cy="12" r="9.34"/><path d="m7.9 12 2.74 2.76 5.75-5.84"/></g>"##,
        "todo-selected": ##"<path fill="#000000" fill-rule="evenodd" d="M12 1.91a10.09 10.09 0 1 1 0 20.18 10.09 10.09 0 1 1 0-20.18ZM6.94 12.65l2.96 2.98a.99.99 0 0 0 1.4 0l5.87-6.02a.95.95 0 0 0-1.36-1.33l-5.22 5.33-2.3-2.31a.96.96 0 0 0-1.35 1.35Z"/>"##,
        "todo-small": ##"<g fill="none" stroke="#000000" stroke-width="1.82" stroke-linecap="round" stroke-linejoin="round"><circle cx="12" cy="12" r="9.34"/><path d="m7.9 12 2.74 2.76 5.75-5.84"/></g>"##,
        "window-regular": ##"<g fill="none" stroke="#000000" stroke-width="1.57" stroke-linecap="round" stroke-linejoin="round"><rect x="2.35" y="3.55" width="19.3" height="16.9" rx="3.75"/><path d="M2.58 8.87h18.84M6.32 6.25h.05m2.78 0h.05"/></g>"##,
        "window-small": ##"<g fill="none" stroke="#000000" stroke-width="1.82" stroke-linecap="round" stroke-linejoin="round"><rect x="2.35" y="3.55" width="19.3" height="16.9" rx="3.75"/><path d="M2.58 8.87h18.84M6.32 6.25h.05m2.78 0h.05"/></g>"##,
    ]
}
#endif
