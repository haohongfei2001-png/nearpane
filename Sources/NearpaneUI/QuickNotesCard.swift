import AppKit
import SwiftUI
import NearpaneCore

private typealias ViewState<Value> = State<Value>

private enum QuickNotesMetrics {
    static let inset = 14.0
    static let bodySize: CGFloat = 15
    static let bodySpacing: CGFloat = 3
    static let taskSize: CGFloat = 13
    static let actionSide = 28.0
    static let sectionGap = 16.0
    static let blockGap = 8.0

    static func textHeight(_ body: String, width: Double, size: CGFloat, spacing: CGFloat) -> Double {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = spacing
        let measured = body.isEmpty ? " " : (body.hasSuffix("\n") ? body + " " : body)
        let rect = (measured as NSString).boundingRect(
            with: NSSize(width: max(1, width), height: 10_000),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: NSFont.systemFont(ofSize: size), .paragraphStyle: paragraph])
        return ceil(rect.height) + 8
    }
}

private struct NotebookBoardButtonStyle: ButtonStyle {
    @ViewState private var hovered = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color(nsColor: SidebarTextColor.secondary)
                        .opacity(configuration.isPressed ? 0.10 : (hovered ? 0.05 : 0)))
            }
            .onHover { hovered = $0 }
    }
}

extension SidebarNotebook {
    var sidebarMinimumHeight: Double { readable ? 88 : 128 }

    func sidebarHeight(width: Double) -> Double {
        guard readable else { return 128 }
        let blocks = days.last?.blocks ?? []
        let availableTextWidth = max(100, width - 2 * Double(QuickNotesMetrics.inset))
        let bodyHeight = blocks.reduce(0.0) { height, block in
            height + (block.kind == .task
                ? Self.taskRowHeight(block.body, width: availableTextWidth - 28)
                : Self.editorHeight(block.body, width: availableTextWidth)) + Double(QuickNotesMetrics.blockGap)
        }
        return min(280, max(112, bodyHeight + 48))
    }

    static func editorHeight(_ body: String, width: Double) -> Double {
        min(360, max(34, QuickNotesMetrics.textHeight(body, width: width,
            size: QuickNotesMetrics.bodySize, spacing: QuickNotesMetrics.bodySpacing)))
    }

    static func taskRowHeight(_ body: String, width: Double) -> Double {
        min(80, max(QuickNotesMetrics.actionSide,
            QuickNotesMetrics.textHeight(body, width: width, size: QuickNotesMetrics.taskSize, spacing: 1)))
    }
}

/// The sidebar is a live window onto one persistent notebook. Days and blocks
/// are internal pagination units; no block is presented as an independent note.
struct QuickNotesCard: View {
    let notebook: SidebarNotebook
    let openLibrary: (UUID?) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var secondary: Color { Color(nsColor: SidebarTextColor.secondary) }
    private var currentBlockID: UUID? {
        notebook.days.last(where: {
            $0.dateKey == Self.currentDayKey && $0.timeZoneIdentifier == TimeZone.current.identifier
        })?.blocks.last(where: { $0.kind == .note })?.id
    }

    private static var currentDayKey: String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let c = calendar.dateComponents([.year, .month, .day], from: Date())
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if notebook.readable {
                ScrollViewReader { proxy in
                    GeometryReader { geometry in
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: QuickNotesMetrics.sectionGap) {
                                if !notebook.contents.undatedBlocks.isEmpty {
                                    undatedSection
                                }
                                ForEach(notebook.days) { day in
                                    daySection(day, width: max(120, geometry.size.width))
                                        .id("day-" + day.id)
                                }
                            }
                            .padding(.horizontal, QuickNotesMetrics.inset)
                            .padding(.top, 12)
                            .padding(.bottom, 8)
                        }
                        .scrollIndicators(.automatic)
                        .overlayScrollbars()
                        .accessibilityIdentifier("quick-notes-timeline")
                        .onAppear {
                            _ = notebook.ensureCurrentWritingBlock()
                            scrollToLatest(proxy)
                        }
                        .onChange(of: notebook.days.last?.blocks.last?.id) { _, _ in
                            scrollToLatest(proxy)
                        }
                        .onChange(of: notebook.days.last?.dateKey) { _, _ in
                            scrollToLatest(proxy)
                        }
                    }
                }
            } else {
                ScrollView { NotebookSaveStatus(notebook: notebook).padding(QuickNotesMetrics.inset) }
            }

            Rectangle().fill(secondary.opacity(0.12)).frame(height: 0.5)
            HStack(spacing: 5) {
                Button {
                    NotebookTextEditor.finishMarkedText()
                    notebook.markBoardInUse()
                    _ = notebook.appendTaskBlock()
                    _ = notebook.appendTextBlock()
                } label: {
                    Image(systemName: "checklist")
                        .font(.system(size: 13))
                        .foregroundStyle(secondary)
                        .frame(width: QuickNotesMetrics.actionSide, height: QuickNotesMetrics.actionSide)
                        .contentShape(Rectangle())
                }
                .buttonStyle(NotebookBoardButtonStyle())
                .help("在今天添加待办")
                .accessibilityLabel("添加待办")
                .accessibilityIdentifier("quick-notes-add-task")

                Spacer(minLength: 4)

                Button {
                    NotebookTextEditor.finishMarkedText()
                    openLibrary(nil)
                } label: {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 13))
                        .foregroundStyle(secondary)
                        .frame(width: QuickNotesMetrics.actionSide, height: QuickNotesMetrics.actionSide)
                        .contentShape(Rectangle())
                }
                .buttonStyle(NotebookBoardButtonStyle())
                .help("搜索和浏览记事本")
                .accessibilityLabel("搜索和浏览记事本")
                .accessibilityIdentifier("quick-notes-open-library")
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 3)

            if notebook.issue != nil { NotebookSaveStatus(notebook: notebook).padding(.horizontal, 12).padding(.bottom, 8) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .simultaneousGesture(TapGesture().onEnded { notebook.markBoardInUse() })
        .onAppear { _ = notebook.ensureCurrentWritingBlock() }
    }

    private func scrollToLatest(_ proxy: ScrollViewProxy) {
        guard let last = notebook.days.last?.blocks.last else { return }
        DispatchQueue.main.async {
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.12)) {
                proxy.scrollTo(last.id, anchor: .bottom)
            }
        }
    }

    private func daySection(_ day: SidebarNotebook.Day, width: Double) -> some View {
        LazyVStack(alignment: .leading, spacing: QuickNotesMetrics.blockGap) {
            HStack(spacing: 8) {
                Text(dateTitle(day))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(secondary)
                Rectangle().fill(secondary.opacity(0.16)).frame(height: 0.5)
            }
            ForEach(day.blocks) { block in
                blockView(block, width: width)
                    .id(block.id)
            }
        }
    }

    private var undatedSection: some View {
        VStack(alignment: .leading, spacing: QuickNotesMetrics.blockGap) {
            HStack(spacing: 8) {
                Text("日期不详 · 迁移的旧资料")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(secondary)
                Rectangle().fill(secondary.opacity(0.16)).frame(height: 0.5)
            }
            ForEach(notebook.contents.undatedBlocks) { block in
                blockView(block, width: 220).id(block.id)
            }
        }
        .accessibilityIdentifier("quick-notes-undated-legacy")
    }

    @ViewBuilder private func blockView(_ block: SidebarNotebook.Record, width: Double) -> some View {
        if block.kind == .task {
            taskRow(block, width: width)
        } else {
            let editorWidth = max(120, width - 2 * QuickNotesMetrics.inset)
            NotebookTextEditor(
                text: Binding(get: { notebook.record(block.id)?.body ?? "" },
                              set: {
                                  notebook.markBoardInUse()
                                  if block.id == notebook.activeRecordID { _ = notebook.updateSidebarBody(block.id, body: $0) }
                                  else { _ = notebook.updateRecord(block.id, body: $0) }
                              }),
                identifier: block.id == currentBlockID ? "quick-notes-editor" : "quick-notes-editor-" + block.id.uuidString,
                fontSize: QuickNotesMetrics.bodySize,
                lineSpacing: QuickNotesMetrics.bodySpacing,
                foreground: SidebarTextColor.primary)
                .frame(height: SidebarNotebook.editorHeight(block.body, width: editorWidth))
                .overlay(alignment: .topLeading) {
                    if block.body.isEmpty {
                        Text(block.id == currentBlockID ? "随时在这里继续写下去…" : " ")
                            .font(.system(size: QuickNotesMetrics.bodySize))
                            .foregroundStyle(secondary)
                            .padding(.top, 3)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                .accessibilityIdentifier("quick-notes-text-block-" + block.id.uuidString)
        }
    }

    private func taskRow(_ item: SidebarNotebook.Record, width: Double) -> some View {
        HStack(alignment: .top, spacing: 7) {
            Button {
                NotebookTextEditor.finishMarkedText()
                notebook.markBoardInUse()
                _ = notebook.setCompleted(item.id, completed: !item.isCompleted)
            } label: {
                ZStack {
                    Circle().strokeBorder(secondary.opacity(item.isCompleted ? 0.42 : 0.65), lineWidth: 0.9)
                    if item.isCompleted {
                        Image(systemName: "checkmark")
                            .font(.system(size: 8, weight: .medium))
                            .foregroundStyle(secondary)
                    }
                }
                .frame(width: 15, height: 15)
                .frame(width: 24, height: QuickNotesMetrics.actionSide)
                .contentShape(Rectangle())
            }
            .buttonStyle(NotebookBoardButtonStyle())
            .accessibilityLabel(item.isCompleted ? "取消完成" : "完成待办")
            .accessibilityIdentifier("quick-notes-toggle-" + item.id.uuidString)

            NotebookTextEditor(
                text: Binding(get: { notebook.record(item.id)?.body ?? "" },
                              set: { notebook.markBoardInUse(); _ = notebook.updateRecord(item.id, body: $0) }),
                identifier: "quick-notes-task-editor-" + item.id.uuidString,
                fontSize: QuickNotesMetrics.taskSize,
                foreground: SidebarTextColor.primary)
                .frame(height: SidebarNotebook.taskRowHeight(item.body, width: max(100, width - 36)))
                .opacity(item.isCompleted ? 0.48 : 1)
                .overlay(alignment: .topLeading) {
                    if item.body.isEmpty {
                        Text("接下来要做的事…")
                            .font(.system(size: QuickNotesMetrics.taskSize))
                            .foregroundStyle(secondary)
                            .padding(.top, 3)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
        }
    }

    private func dateTitle(_ day: SidebarNotebook.Day) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(identifier: day.timeZoneIdentifier) ?? .current
        formatter.dateFormat = "yyyy-MM-dd"
        guard let date = formatter.date(from: day.dateKey) else { return day.dateKey }
        formatter.dateFormat = "M月d日 · EEEE"
        let label = formatter.string(from: date)
        guard notebook.days.filter({ $0.dateKey == day.dateKey }).count > 1 else { return label }
        return label + " · " + (formatter.timeZone.abbreviation(for: day.firstEntryAt) ?? day.timeZoneIdentifier)
    }
}

struct NotebookSaveStatus: View {
    let notebook: SidebarNotebook
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if let issue = notebook.issue {
                Text(issue).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if notebook.hasUnsavedChanges {
                Button("重试保存") { _ = notebook.retrySave() }
                    .font(.caption).buttonStyle(.borderless)
            } else if notebook.recoveryAvailable {
                Button("恢复最近保存的副本") { _ = notebook.recoverLastSavedCopy() }
                    .font(.caption).buttonStyle(.borderless)
            }
        }
    }
}
