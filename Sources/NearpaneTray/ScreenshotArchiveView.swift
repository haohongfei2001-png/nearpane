import SwiftUI
import RiftletCore
import Observation

private typealias ViewState<T> = State<T>

/// Browsing position belongs to the retained main window, not a library session.
/// Keeping only identifiers lets the archive close its files while Settings is open.
@MainActor @Observable public final class ScreenshotArchiveNavigationState {
    public var pageNumber = 0
    public var selectedID: UUID?
    public init() {}
}

@MainActor public struct ScreenshotArchiveView: View {
    private let module: TrayModule
    private let openSettings: (() -> Void)?
    private let navigation: ScreenshotArchiveNavigationState?
    @ViewState private var localNavigation = ScreenshotArchiveNavigationState()

    public init(module: TrayModule, openSettings: (() -> Void)? = nil,
                navigation: ScreenshotArchiveNavigationState? = nil) {
        self.module = module
        self.openSettings = openSettings
        self.navigation = navigation
    }

    public var body: some View {
        content
            .task(id: module.active) { await module.openArchive() }
            .onDisappear { module.closeArchive() }
    }

    @ViewBuilder private var content: some View {
        if let session = module.archiveSession {
            ArchiveBrowser(module: module, session: session, navigation: navigation ?? localNavigation)
                .id(session)
        } else if module.connecting || module.archiveOpening {
            ProgressView("正在连接截图资料库…").frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ContentUnavailableView {
                Label(module.active ? "截图资料库已断开" : "截图模块已停用", systemImage: "photo.stack")
            } description: {
                if let issue = module.issue { Text(issue) }
            } actions: {
                if let openSettings { Button("截图设置", action: openSettings) }
            }
        }
    }
}

@MainActor private struct ArchiveBrowser: View {
    let module: TrayModule
    let session: UUID
    let navigation: ScreenshotArchiveNavigationState
    @ViewState private var page: ScreenshotArchivePage?
    @ViewState private var failed = false
    @ViewState private var retry = 0
    @ViewState private var copyNotice: String?
    @ViewState private var restoration: String?
    @ViewState private var confirmingRecovery = false
    @ViewState private var deleting = false

    var body: some View {
        Group {
            if failed {
                ContentUnavailableView {
                    Label("暂时无法读取截图仓库", systemImage: "photo.badge.exclamationmark")
                } actions: { Button("重新读取") { retry += 1 } }
            } else if let page {
                if page.entries.isEmpty {
                    ContentUnavailableView("还没有截图", systemImage: "photo.stack",
                                           description: Text("收录到 Nearpane 的截图会显示在这里。"))
                } else {
                    GeometryReader { geometry in
                        if let entry = page.entries.first(where: { $0.id == navigation.selectedID }) {
                            // Keep the library in sight when two 140-point cards and
                            // a readable inspector fit. Narrow settings show one pane.
                            if geometry.size.width >= 600 {
                                HStack(spacing: 16) {
                                    library(page)
                                    Divider()
                                    detail(entry)
                                        .frame(width: min(300, geometry.size.width * 0.40))
                                }
                            } else {
                                detail(entry)
                            }
                        } else {
                            library(page)
                        }
                    }
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: LoadKey(page: navigation.pageNumber, revision: module.archiveRevision, retry: retry)) {
            do {
                let next = try await module.archivePage(offset: navigation.pageNumber * ScreenshotArchivePage.size, session: session)
                try Task.checkCancellation()
                if next.entries.isEmpty, navigation.pageNumber > 0 {
                    page = nil; navigation.pageNumber -= 1; return
                }
                page = next
                if !next.entries.contains(where: { $0.id == navigation.selectedID }) { navigation.selectedID = nil }
                failed = false
            } catch {
                if !Task.isCancelled { failed = true; page = nil }
            }
        }
        .onChange(of: navigation.selectedID) { _, _ in copyNotice = nil }
    }

    private struct LoadKey: Equatable {
        let page: Int
        let revision: UInt64
        let retry: Int
    }

    private func library(_ page: ScreenshotArchivePage) -> some View {
        VStack(spacing: 8) {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 16)],
                          alignment: .leading, spacing: 14) {
                    ForEach(page.dateSections(), id: \.period) { section in
                        Section {
                            ForEach(section.entries) { entry in
                                Button { navigation.selectedID = entry.id } label: {
                                    VStack(alignment: .leading, spacing: 3) {
                                        ArchiveImage(module: module, session: session, entry: entry,
                                                     pixels: 480, selected: navigation.selectedID == entry.id)
                                            .frame(height: 108)
                                            .padding(.bottom, 2)
                                        Text(entry.date, format: .dateTime.hour().minute())
                                            .monospacedDigit()
                                        Text(entry.attachment ?? entry.visibility)
                                    }
                                    .foregroundStyle(.secondary)
                                    .font(.caption)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .help(entry.date.formatted(date: .complete, time: .standard))
                                .accessibilityLabel("截图 \(entry.record.sequence)，\(entry.date.formatted())，\(entry.attachment ?? entry.visibility)")
                                .accessibilityIdentifier("archive-capture-\(entry.id.uuidString)")
                            }
                        } header: {
                            Text(section.period.title).font(.subheadline.weight(.medium))
                                .foregroundStyle(.secondary).padding(.top, 6)
                        }
                    }
                }.padding(4)
            }
            .scrollIndicators(.hidden)
            if navigation.pageNumber > 0 || page.hasOlder {
                HStack {
                    Button("上一页") { move(-1) }.disabled(navigation.pageNumber == 0)
                    Spacer()
                    Text("第 \(navigation.pageNumber + 1) 页").font(.caption)
                    Spacer()
                    Button("下一页") { move(1) }.disabled(!page.hasOlder)
                }
            }
        }
    }

    private func move(_ direction: Int) {
        page = nil
        navigation.pageNumber = max(0, navigation.pageNumber + direction)
        navigation.selectedID = nil
    }

    private func detail(_ entry: ScreenshotArchiveEntry) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button { navigation.selectedID = nil } label: { Label("返回截图仓库", systemImage: "chevron.left") }
                Spacer()
                Button {
                    Task {
                        copyNotice = await module.copyArchiveImage(entry.record.image, session: session) ? "已复制原图" : "原图暂时不可用"
                    }
                } label: { Label("复制", systemImage: "doc.on.doc") }
                .accessibilityIdentifier("screenshot-library-copy")
            }
            ArchiveImage(module: module, session: session, entry: entry, pixels: 1536)
                .frame(maxHeight: .infinity)
            if let copyNotice { Text(copyNotice).font(.caption).foregroundStyle(.secondary) }
            Text("截图 \(entry.record.sequence)").font(.title3.weight(.semibold))
            Text(entry.date.formatted(date: .long, time: .standard)).monospacedDigit()
            Text("\(entry.record.image.pixelWidth) × \(entry.record.image.pixelHeight) px · \(ByteCountFormatter.string(fromByteCount: entry.record.image.byteCount, countStyle: .file))")
                .foregroundStyle(.secondary)
            Text([entry.visibility, entry.attachment].compactMap { $0 }.joined(separator: " · "))
            Button(role: .destructive) {
                deleting = true
                Task {
                    let removed = await module.deleteArchiveImage(entry.record, session: session)
                    deleting = false
                    if navigation.selectedID == entry.id {
                        copyNotice = removed ? nil : "暂时无法删除。请稍后重试，或检查原图是否仍可访问。"
                    }
                }
            } label: { Label(deleting ? "正在移到废纸篓…" : "移到废纸篓", systemImage: "trash") }
                .disabled(deleting)
                .help("将 Nearpane 保存的原图移到废纸篓；外部原文件和已有附件不受影响。")
                .accessibilityIdentifier("screenshot-library-delete")
            if let restoration {
                if confirmingRecovery {
                    Text("请先检查原草稿里的已有附件，避免重复。核对后仍需再次点击托盘中的原图；到期图片可在托盘历史中找到。")
                        .font(.caption).foregroundStyle(.secondary)
                    Button("已核对，准备重新附加") {
                        Task {
                            copyNotice = await module.restoreArchiveImage(entry.record, session: session, confirmedRecovery: true)
                                ? "已准备重新附加，请返回原草稿后再点击原图。" : "未能准备再次附加，原图已保留。"
                            confirmingRecovery = false
                        }
                    }
                } else {
                    Button(restoration) {
                        if restoration == "核对后重新附加" { confirmingRecovery = true }
                        else {
                            Task {
                                copyNotice = await module.restoreArchiveImage(entry.record, session: session, confirmedRecovery: false)
                                    ? "已恢复到托盘" : "未能恢复，原图已保留。"
                                self.restoration = await module.archiveRestoration(entry.record, session: session)
                            }
                        }
                    }.accessibilityIdentifier("screenshot-library-restore")
                }
            }
        }.font(.callout).frame(maxWidth: .infinity, alignment: .leading)
            .task(id: entry.record.id.uuidString + "-" + String(entry.record.visibilityRevision)) {
                confirmingRecovery = false
                restoration = await module.archiveRestoration(entry.record, session: session)
            }
    }
}

@MainActor private struct ArchiveImage: View {
    let module: TrayModule
    let session: UUID
    let entry: ScreenshotArchiveEntry
    let pixels: Int
    var selected = false
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var colorScheme
    @ViewState private var image: CGImage?
    @ViewState private var loaded = false

    var body: some View {
        ZStack {
            let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
            shape.fill(Color(nsColor: .controlBackgroundColor))
                .overlay { shape.fill(Color.primary.opacity(colorScheme == .dark ? 0.035 : 0.018)) }
                .overlay {
                    shape.strokeBorder(selected ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary.opacity(contrast == .increased ? 0.55 : 0.15)),
                                       lineWidth: selected || contrast == .increased ? 2 : 1)
                }
            if let image {
                Image(decorative: image, scale: 1).resizable().scaledToFit().padding(10)
            } else if loaded {
                Label("图像不可用", systemImage: "photo").foregroundStyle(.secondary).font(.caption)
            }
        }
        .onDrag { module.archiveDragProvider(entry.record.image, session: session) }
        .task(id: entry.record.image) {
            loaded = false
            image = nil
            let rendered = await module.archiveImage(entry.record.image, pixels: pixels, session: session)
            guard !Task.isCancelled else { return }
            image = rendered
            loaded = true
        }
    }
}
