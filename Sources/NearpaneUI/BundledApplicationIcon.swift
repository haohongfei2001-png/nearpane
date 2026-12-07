import AppKit
import SwiftUI

private typealias IconState<Value> = State<Value>

/// Product chrome uses the approved packaged pixels, without a system icon lookup.
@MainActor
final class BundledApplicationIcon {
    static let shared = BundledApplicationIcon()
    private var pending: Task<Data?, Never>?
    private var resolved = false
    private var cached: NSImage?

    init(resource: @escaping @Sendable () -> URL? = {
        Bundle.main.url(forResource: "Nearpane", withExtension: "icns")
    }) {
        pending = Task.detached(priority: .utility) {
            guard let url = resource(), url.isFileURL else { return nil }
            return try? Data(contentsOf: url)
        }
    }

    func image() async -> NSImage? {
        guard !resolved, let pending else { return cached }
        let bytes = await pending.value
        // Multiple surfaces can await the same read; decode its bytes only once.
        if !resolved {
            cached = bytes.flatMap { NSImage(data: $0) }
            resolved = true
            self.pending = nil
        }
        return cached
    }
}

@MainActor
struct BundledApplicationIconView: View {
    @IconState private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable()
            } else {
                Color.clear
            }
        }
        .task {
            let loaded = await BundledApplicationIcon.shared.image()
            guard !Task.isCancelled else { return }
            image = loaded
        }
    }
}
