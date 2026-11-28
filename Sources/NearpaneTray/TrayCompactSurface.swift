import AppKit
import SwiftUI
import UniformTypeIdentifiers
import RiftletCore
import NearpaneCore

private typealias ViewState<T> = State<T>

/// A retained-content entry into the same tray, not a second queue. Opening it
/// never attaches or consumes a screenshot; drag exports the original asset.
public struct TrayCompactSurface: View {
    private let module: TrayModule
    private let horizontal: Bool
    private let onExpand: () -> Void

    public init(_ module: TrayModule, horizontal: Bool = false, onExpand: @escaping () -> Void) {
        self.module = module
        self.horizontal = horizontal
        self.onExpand = onExpand
    }

    public var body: some View {
        Group {
            if horizontal {
                VStack(spacing: 8) { cameraEntry; content; folder }
            } else {
                HStack(spacing: 8) { cameraEntry; content; folder }
            }
        }
        .padding(horizontal ? 8 : 6)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("截图与文件托盘")
        .accessibilityIdentifier("tray-compact-content")
        .help(module.issue ?? module.attachmentFeedback ?? "展开截图与文件")
    }

    @ViewBuilder private var cameraEntry: some View {
        // Match the retained tray's real slot policy, including a user-disabled
        // capture entry. A stowed surface must not invent an inert camera.
        if !module.connected || module.captureEntry { camera }
    }

    private var camera: some View {
        Button {
            onExpand()
            Task {
                if !module.connected { await module.connect() }
                if !module.expanded { module.toggleMenu() }
            }
        } label: {
            Image(systemName: "camera").font(.system(size: 17, weight: .regular))
                .frame(width: 30, height: 26).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color(nsColor: SidebarTextColor.primary))
        .accessibilityLabel("展开截图方式")
        .accessibilityIdentifier("tray-camera-entry")
    }

    private var folder: some View {
        Button(action: onExpand) {
            Image(systemName: "folder").font(.system(size: 17, weight: .regular))
                .frame(width: 30, height: 26).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color(nsColor: SidebarTextColor.primary))
        .accessibilityLabel("展开文件拖放区")
        .accessibilityIdentifier("tray-file-drop")
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            let files = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
            guard !files.isEmpty else { return false }
            Task {
                for provider in files {
                    let url: URL? = await withCheckedContinuation { resume in
                        provider.loadDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier) { data, _ in
                            resume.resume(returning: data.flatMap { URL(dataRepresentation: $0, relativeTo: nil) })
                        }
                    }
                    if let url, url.isFileURL { await module.importFiles([url]) }
                }
            }
            return true
        }
    }

    private var content: some View {
        Button(action: onExpand) {
            ZStack {
                if !module.rows.isEmpty {
                    ForEach(Array(module.rows.prefix(3).reversed().enumerated()), id: \.element.id) { index, row in
                        CompactTrayImage(module: module, row: row)
                            .frame(width: 32, height: 22)
                            .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 3))
                            .clipShape(RoundedRectangle(cornerRadius: 3))
                            .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(.primary.opacity(0.1), lineWidth: 0.5))
                            .offset(x: CGFloat(index) * 2 - 2, y: CGFloat(index) * 1.5 - 1.5)
                    }
                } else if let file = module.files.first {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: file.url.path))
                        .resizable().scaledToFit().frame(width: 26, height: 26)
                } else {
                    Color.clear
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("展开截图与文件")
        .accessibilityValue(module.rows.isEmpty && module.files.isEmpty ? "空托盘" : "保留的截图与文件")
        .accessibilityIdentifier("tray-retained-content")
        .onDrag {
            if let row = module.rows.first, let session = module.archiveSession {
                return module.archiveDragProvider(row.image, session: session)
            }
            if let file = module.files.first { return NSItemProvider(object: file.url as NSURL) }
            return NSItemProvider()
        }
    }
}

private struct CompactTrayImage: View {
    let module: TrayModule
    let row: AssetRecord
    @ViewState private var pixels: CGImage?

    var body: some View {
        Group {
            if let pixels { Image(decorative: pixels, scale: 2).resizable().scaledToFit() }
            else { Color.clear }
        }
        .task(id: row.id) { module.thumbnail(row, pixels: 96) { pixels = $0 } }
        .accessibilityHidden(true)
    }
}
