import AppKit
import SwiftUI

private typealias IconState<Value> = State<Value>

/// IconServices can block when first contacting a file provider. Archive and
/// board layout must not wait for it on the main thread; keep the cache bounded.
private actor SavedFileIcons {
    static let shared = SavedFileIcons()
    private let cache = NSCache<NSURL, NSImage>()
    init() { cache.countLimit = 128 }
    func image(for url: URL) -> NSImage {
        if let found = cache.object(forKey: url as NSURL) { return found }
        let image = NSWorkspace.shared.icon(forFile: url.path)
        cache.setObject(image, forKey: url as NSURL)
        return image
    }
}

struct SavedFileIcon: View {
    let url: URL
    let size: CGFloat
    @IconState private var resolved: (url: URL, image: NSImage)?

    var body: some View {
        Group {
            if let resolved, resolved.url == url { Image(nsImage: resolved.image).resizable().scaledToFit() }
            else { Image(systemName: "doc").resizable().scaledToFit().foregroundStyle(.secondary).padding(3) }
        }
        .frame(width: size, height: size)
        .task(id: url) {
            let value = await SavedFileIcons.shared.image(for: url)
            guard !Task.isCancelled else { return }
            resolved = (url, value)
        }
        .accessibilityHidden(true)
    }
}
