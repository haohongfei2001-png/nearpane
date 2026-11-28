import AppKit
import SwiftUI
import NearpaneCore

/// Notes owns its text layout. The host owns the material, radius and allocated
/// frame, including the separate 44-point entry used under layout pressure.
private enum QuickNotesMetrics {
    static let inset = 16.0
    static let bodySize: CGFloat = 16
    static let bodySpacing: CGFloat = 3
    static let taskSize: CGFloat = 14
    static let taskSpacing: CGFloat = 2
    static let actionSide = 28.0
    static let actionGap = 4.0
    static let taskGap = 6.0
    static let rowGap = 4.0
    static let dividerExtent = 16.5
    static let idleHeight = 108.0

    static func textHeight(_ body: String, width: Double, size: CGFloat, spacing: CGFloat) -> Double {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = spacing
        let measured = body.isEmpty ? " " : (body.hasSuffix("\n") || body.hasSuffix("\r") ? body + " " : body)
        let rect = (measured as NSString).boundingRect(with: NSSize(width: max(1, width), height: 10_000),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: NSFont.systemFont(ofSize: size), .paragraphStyle: paragraph])
        // The production NSTextView has a three-point top and bottom inset.
        return ceil(rect.height) + 6
    }
}

private struct QuickNotesControlStyle: ButtonStyle {
    @State private var hovered = false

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
    /// An intrinsic request to the shared compositor, not another width or
    /// material system. The host can provide less space; content then scrolls.
    func sidebarHeight(width: Double) -> Double {
        if !readable { return 128 }
        let issueHeight = issue == nil ? 0.0 : 56.0
        guard activeRecord != nil || !unfinishedTasks.isEmpty else { return QuickNotesMetrics.idleHeight + issueHeight }
        let contentWidth = width - 2 * QuickNotesMetrics.inset
        let note = activeRecord.map {
            Self.editorHeight($0.body, width: contentWidth) + QuickNotesMetrics.actionGap + QuickNotesMetrics.actionSide
        } ?? QuickNotesMetrics.actionSide
        let tasks = unfinishedTasks.prefix(3)
        let rows = tasks.reduce(0.0) {
            $0 + Self.taskRowHeight($1.body, width: contentWidth - QuickNotesMetrics.actionSide - QuickNotesMetrics.taskGap)
        } + Double(max(0, tasks.count - 1)) * QuickNotesMetrics.rowGap
        let separation = tasks.isEmpty ? 0 : (activeRecord == nil ? 8 : QuickNotesMetrics.dividerExtent)
        return min(280, 2 * QuickNotesMetrics.inset + note + separation + rows + issueHeight)
    }

    static func editorHeight(_ body: String, width: Double) -> Double {
        min(132, max(64, QuickNotesMetrics.textHeight(body, width: width,
            size: QuickNotesMetrics.bodySize, spacing: QuickNotesMetrics.bodySpacing)))
    }

    static func taskRowHeight(_ body: String, width: Double) -> Double {
        min(64, max(QuickNotesMetrics.actionSide, QuickNotesMetrics.textHeight(body, width: width,
            size: QuickNotesMetrics.taskSize, spacing: QuickNotesMetrics.taskSpacing)))
    }
}

/// One piece of paper: an active thought followed by a bounded list of actions.
struct QuickNotesCard: View {
    let notebook: SidebarNotebook
    let openLibrary: (UUID?) -> Void
    @State private var hovered = false
    @State private var noteFocus = 0
    @State private var focusedTask: UUID?
    @State private var taskFocus = 0
    @State private var completedFeedback: UUID?
    @State private var calculationResult: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var visibleTasks: [SidebarNotebook.Record] {
        notebook.records.filter { $0.kind == .task && (!$0.isCompleted || $0.id == completedFeedback) }
            .sorted { $0.createdAt < $1.createdAt }
    }
    private var idle: Bool { notebook.activeRecord == nil && visibleTasks.isEmpty }
    private var secondary: Color { Color(nsColor: SidebarTextColor.secondary) }

    var body: some View {
        GeometryReader { geometry in
            let verticalInset = geometry.size.height <= 72 ? 6.0
                : (geometry.size.height < QuickNotesMetrics.idleHeight ? 8.0 : QuickNotesMetrics.inset)
            let issueAllowance = notebook.issue == nil ? 0.0 : 56.0
            let editorBudget = max(22, geometry.size.height - 2 * verticalInset
                - QuickNotesMetrics.actionGap - QuickNotesMetrics.actionSide - issueAllowance)
            if !notebook.readable {
                ScrollView { NotebookSaveStatus(notebook: notebook) }.padding(QuickNotesMetrics.inset)
            } else if idle {
                if geometry.size.height < QuickNotesMetrics.idleHeight - 1, notebook.issue == nil {
                    // The host may tighten a normal card before stowing it. Keep
                    // capture and both primary actions reachable in that space.
                    taskOnlyEntry.padding(.horizontal, QuickNotesMetrics.inset)
                        .frame(maxHeight: .infinity)
                } else {
                    VStack(alignment: .leading, spacing: QuickNotesMetrics.actionGap) {
                        startButton(paper: true).frame(minHeight: 44, maxHeight: .infinity, alignment: .topLeading)
                        actionRow
                        if notebook.issue != nil { NotebookSaveStatus(notebook: notebook).padding(.top, 4) }
                    }
                    .padding(QuickNotesMetrics.inset)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            } else {
                VStack(spacing: 0) {
                    ScrollViewReader { proxy in
                        ScrollView {
                            VStack(alignment: .leading, spacing: 0) {
                                if let note = notebook.activeRecord {
                                    noteEditor(note, width: geometry.size.width, availableHeight: editorBudget)
                                        .id(note.id)
                                    actionRow.padding(.top, QuickNotesMetrics.actionGap)
                                    if !visibleTasks.isEmpty { taskDivider }
                                } else {
                                    taskOnlyEntry.padding(.bottom, visibleTasks.isEmpty ? 0 : 8)
                                }
                                VStack(alignment: .leading, spacing: QuickNotesMetrics.rowGap) {
                                    ForEach(visibleTasks) { item in
                                        taskRow(item, width: geometry.size.width).id(item.id)
                                    }
                                }
                            }
                            .overlayScrollbars()
                        }.scrollIndicators(.automatic)
                            .onChange(of: taskFocus) { _, _ in
                                if let id = focusedTask { withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) { proxy.scrollTo(id, anchor: .bottom) } }
                            }
                            .onChange(of: noteFocus) { _, _ in
                                if let id = notebook.activeRecordID { proxy.scrollTo(id, anchor: .top) }
                            }
                    }
                    if notebook.issue != nil { NotebookSaveStatus(notebook: notebook).padding(.top, 5) }
                }
                .padding(.horizontal, QuickNotesMetrics.inset)
                .padding(.vertical, verticalInset)
            }
        }
        .onHover { hovered = $0 }
        .task(id: completedFeedback) {
            guard completedFeedback != nil else { return }
            try? await Task.sleep(for: .milliseconds(850))
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { completedFeedback = nil }
        }
        .onDisappear { completedFeedback = nil }
    }

    private func startButton(paper: Bool = false) -> some View {
        Button(action: newNote) {
            Text(paper ? "随手记下一个\n想法…" : "记下一个想法…")
                .font(.system(size: paper ? QuickNotesMetrics.bodySize : QuickNotesMetrics.taskSize))
                .lineSpacing(paper ? QuickNotesMetrics.bodySpacing : 0)
                .lineLimit(paper ? 2 : 1)
                .multilineTextAlignment(.leading)
                .foregroundStyle(secondary)
                .frame(maxWidth: .infinity, maxHeight: paper ? .infinity : nil,
                       alignment: paper ? .topLeading : .leading)
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel("开始记录")
            .accessibilityIdentifier("quick-notes-start")
            .contextMenu {
                Button("在仓库中查看") {
                    NotebookTextEditor.finishMarkedText()
                    openLibrary(notebook.activeRecordID ?? visibleTasks.first?.id)
                }
                    .accessibilityIdentifier("quick-notes-open-library")
            }
    }

    private var taskOnlyEntry: some View {
        HStack(spacing: 4) {
            startButton().frame(maxWidth: .infinity, alignment: .leading)
            primaryActions
        }.frame(height: QuickNotesMetrics.actionSide)
    }

    private var taskDivider: some View {
        Rectangle().fill(secondary.opacity(0.16)).frame(height: 0.5)
            .padding(.vertical, 8).accessibilityHidden(true)
    }

    private func noteEditor(_ note: SidebarNotebook.Record, width: Double, availableHeight: Double) -> some View {
        NotebookTextEditor(text: Binding(get: { notebook.records.first { $0.id == note.id }?.body ?? "" },
            set: { calculationResult = nil; _ = notebook.updateRecord(note.id, body: $0) }), identifier: "quick-notes-editor",
            fontSize: QuickNotesMetrics.bodySize, lineSpacing: QuickNotesMetrics.bodySpacing,
            foreground: SidebarTextColor.primary,
            focusRequest: noteFocus, contextMenuActions: noteActions(note))
            .id(note.id)
            .frame(height: visibleTasks.isEmpty ? min(132, availableHeight)
                : min(availableHeight, SidebarNotebook.editorHeight(note.body, width: width - 2 * QuickNotesMetrics.inset)))
            .overlay(alignment: .topLeading) {
                if note.body.isEmpty {
                    Text("随手记下一个\n想法…")
                        .font(.system(size: QuickNotesMetrics.bodySize)).lineSpacing(QuickNotesMetrics.bodySpacing)
                        .lineLimit(availableHeight < 44 ? 1 : 2)
                        .foregroundStyle(secondary)
                        .padding(.top, 3).allowsHitTesting(false).accessibilityHidden(true)
                }
            }
    }

    private func noteActions(_ note: SidebarNotebook.Record) -> [NotebookTextEditor.ContextMenuAction] {
        [
            .init(id: "quick-notes-convert-to-task", title: "转为待办") {
                NotebookTextEditor.finishMarkedText()
                if notebook.convertRecord(note.id, to: .task) { focusedTask = note.id; taskFocus += 1; calculationResult = nil }
            },
            .init(id: "quick-notes-open-library", title: "在仓库中查看") {
                NotebookTextEditor.finishMarkedText(); openLibrary(note.id)
            },
            .init(id: "quick-notes-end", title: "结束当前记录") {
                NotebookTextEditor.finishMarkedText()
                _ = notebook.endNote(); calculationResult = nil
            },
            .init(id: "quick-notes-calculate", title: "计算最后一行") {
                NotebookTextEditor.finishMarkedText()
                if let note = notebook.record(note.id) {
                    let line = note.body.split(whereSeparator: \.isNewline).last.map(String.init) ?? ""
                    calculationResult = NoteArithmetic.result(line) ?? "表达式不完整"
                }
            }
        ]
    }

    private func taskRow(_ item: SidebarNotebook.Record, width: Double) -> some View {
        HStack(alignment: .top, spacing: QuickNotesMetrics.taskGap) {
            Button {
                NotebookTextEditor.finishMarkedText()
                let completed = !item.isCompleted
                if notebook.setCompleted(item.id, completed: completed) {
                    completedFeedback = completed ? item.id : nil
                }
            } label: {
                ZStack {
                    Circle().strokeBorder(secondary.opacity(item.isCompleted ? 0.4 : 0.6), lineWidth: 0.9)
                    if item.isCompleted {
                        Image(systemName: "checkmark").font(.system(size: 8, weight: .medium)).foregroundStyle(secondary)
                    }
                }.frame(width: 15, height: 15)
                    .frame(width: QuickNotesMetrics.actionSide, height: QuickNotesMetrics.actionSide)
                    .contentShape(Rectangle())
            }.buttonStyle(QuickNotesControlStyle())
                .accessibilityLabel(item.isCompleted ? "取消完成" : "完成待办")
                .accessibilityIdentifier("quick-notes-toggle-" + item.id.uuidString)
            NotebookTextEditor(text: Binding(get: { notebook.records.first { $0.id == item.id }?.body ?? "" },
                set: { _ = notebook.updateRecord(item.id, body: $0) }),
                identifier: "quick-notes-task-editor-" + item.id.uuidString,
                fontSize: QuickNotesMetrics.taskSize, lineSpacing: QuickNotesMetrics.taskSpacing,
                foreground: SidebarTextColor.primary,
                focusRequest: focusedTask == item.id ? taskFocus : 0,
                contextMenuActions: [
                    .init(id: "quick-notes-task-to-note-" + item.id.uuidString, title: "恢复为普通记录") {
                        NotebookTextEditor.finishMarkedText()
                        if notebook.convertRecord(item.id, to: .note) { noteFocus += 1; focusedTask = nil; calculationResult = nil }
                    },
                    .init(id: "quick-notes-task-library-" + item.id.uuidString, title: "在仓库中查看") {
                        NotebookTextEditor.finishMarkedText(); openLibrary(item.id)
                    }
                ])
                .frame(height: SidebarNotebook.taskRowHeight(item.body,
                    width: width - 2 * QuickNotesMetrics.inset - QuickNotesMetrics.actionSide - QuickNotesMetrics.taskGap))
                .opacity(item.isCompleted ? 0.45 : 1)
                .overlay(alignment: .topLeading) {
                    if item.body.isEmpty {
                        Text("接下来想做的事…").font(.system(size: QuickNotesMetrics.taskSize))
                            .lineSpacing(QuickNotesMetrics.taskSpacing).foregroundStyle(secondary)
                            .padding(.top, 3).allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
        }
    }

    private var actionRow: some View {
        HStack(spacing: 4) {
            if let result = calculationResult {
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(result, forType: .string)
                } label: { Text(result).font(.caption).lineLimit(1) }
                    .buttonStyle(.plain).foregroundStyle(secondary).help("复制计算结果")
            } else {
                smallButton("打开记录仓库", symbol: "tray", id: "quick-notes-open-library") {
                    NotebookTextEditor.finishMarkedText()
                    openLibrary(notebook.activeRecord?.id ?? visibleTasks.first?.id)
                }.opacity(hovered ? 1 : 0).allowsHitTesting(hovered).accessibilityHidden(!hovered)
            }
            Spacer(minLength: 4)
            primaryActions
        }.frame(height: QuickNotesMetrics.actionSide)
    }

    private var primaryActions: some View {
        HStack(spacing: 4) {
            smallButton("添加待办", symbol: "checklist", id: "quick-notes-add-task", action: addTask)
            smallButton("新建记录", symbol: "plus", id: "quick-notes-new", action: newNote)
        }
    }

    private func smallButton(_ label: String, symbol: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 13, weight: .regular))
                .foregroundStyle(secondary)
                .frame(width: QuickNotesMetrics.actionSide, height: QuickNotesMetrics.actionSide).contentShape(Rectangle())
        }.buttonStyle(QuickNotesControlStyle()).help(label).accessibilityLabel(label).accessibilityIdentifier(id)
    }

    private func newNote() {
        NotebookTextEditor.finishMarkedText()
        if notebook.beginNote() != nil { noteFocus += 1; focusedTask = nil; calculationResult = nil }
    }

    private func addTask() {
        NotebookTextEditor.finishMarkedText()
        if let id = notebook.createTask(body: "") { focusedTask = id; taskFocus += 1 }
    }
}

struct NotebookSaveStatus: View {
    let notebook: SidebarNotebook
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if let issue = notebook.issue { Text(issue).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            if notebook.hasUnsavedChanges {
                Button("重试保存") { _ = notebook.retrySave() }.font(.caption).buttonStyle(.borderless)
            } else if notebook.recoveryAvailable {
                Button("恢复最近保存的副本") { _ = notebook.recoverLastSavedCopy() }.font(.caption).buttonStyle(.borderless)
            }
        }
    }
}
