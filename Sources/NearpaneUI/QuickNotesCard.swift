import AppKit
import SwiftUI
import NearpaneCore

private typealias ViewState<Value> = State<Value>

/// Notes owns its text layout. The host owns the material, radius and allocated
/// frame; even under pressure this remains the same directly editable board.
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
    var sidebarMinimumHeight: Double {
        guard readable else { return 128 }
        return (isTaskListExpanded ? 144 : 80) + (issue == nil ? 0 : 56)
    }

    /// Opening the task region shares the board's reading room; the same native
    /// editor keeps the rest of a long note available through internal scrolling.
    func sidebarEditorHeight(_ body: String, width: Double) -> Double {
        min(isTaskListExpanded ? 80 : 132, Self.editorHeight(body, width: width))
    }

    /// An intrinsic request to the shared compositor, not another width or
    /// material system. The host can provide less space; content then scrolls.
    func sidebarHeight(width: Double) -> Double {
        if !readable { return 128 }
        let issueHeight = issue == nil ? 0.0 : 56.0
        let contentWidth = width - 2 * QuickNotesMetrics.inset
        let note = activeRecord.map {
            sidebarEditorHeight($0.body, width: contentWidth)
        } ?? 44
        let closedHeight = 2 * QuickNotesMetrics.inset + note
            + QuickNotesMetrics.actionGap + QuickNotesMetrics.actionSide + issueHeight
        guard isTaskListExpanded else { return min(280, closedHeight) }
        let retainedClosedHeight = closedHeight + (activeRecord.map {
            Self.editorHeight($0.body, width: contentWidth) - note
        } ?? 0)
        let tasks = unfinishedTasks.prefix(3)
        let rows = tasks.reduce(0.0) {
            $0 + Self.taskRowHeight($1.body, width: contentWidth - QuickNotesMetrics.actionSide - QuickNotesMetrics.taskGap)
        } + Double(max(0, tasks.count - 1)) * QuickNotesMetrics.rowGap
        let listHeight = min(144, rows + (tasks.isEmpty ? 0 : QuickNotesMetrics.rowGap) + QuickNotesMetrics.actionSide)
        return min(280, max(retainedClosedHeight, closedHeight + QuickNotesMetrics.dividerExtent + listHeight))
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

/// One piece of paper: an active thought with an explicitly disclosed list below.
struct QuickNotesCard: View {
    let notebook: SidebarNotebook
    let openLibrary: (UUID?) -> Void
    @ViewState private var hovered = false
    @ViewState private var noteFocus = 0
    @ViewState private var focusedTask: UUID?
    @ViewState private var taskFocus = 0
    @ViewState private var completedFeedback: UUID?
    @ViewState private var calculationResult: String?
    @ViewState private var conversionFeedback = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var visibleTasks: [SidebarNotebook.Record] {
        notebook.records.filter { $0.kind == .task && (!$0.isCompleted || $0.id == completedFeedback) }
            .sorted { $0.createdAt < $1.createdAt }
    }
    private var secondary: Color { Color(nsColor: SidebarTextColor.secondary) }

    var body: some View {
        GeometryReader { geometry in
            if notebook.readable, notebook.issue != nil,
               geometry.size.height < notebook.sidebarMinimumHeight {
                // An error can need more room than a thin horizontal bar offers.
                // Keep the editor and retry action on this board and scroll it.
                ScrollView {
                    board(width: geometry.size.width, height: notebook.sidebarMinimumHeight)
                        .frame(height: notebook.sidebarMinimumHeight)
                        .overlayScrollbars()
                }
                .scrollIndicators(.automatic)
                .accessibilityIdentifier("quick-notes-save-recovery-scroll")
            } else {
                board(width: geometry.size.width, height: geometry.size.height)
            }
        }
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .task(id: completedFeedback) {
            guard completedFeedback != nil else { return }
            try? await Task.sleep(for: .milliseconds(850))
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { completedFeedback = nil }
        }
        .task(id: conversionFeedback) {
            guard conversionFeedback else { return }
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            conversionFeedback = false
        }
        .simultaneousGesture(TapGesture().onEnded { notebook.markBoardInUse() })
        .onDisappear { completedFeedback = nil }
    }

    @ViewBuilder private func board(width: Double, height: Double) -> some View {
        let issueAllowance = notebook.issue == nil ? 0.0 : 56.0
        let readingHeight = max(0, height - issueAllowance)
        let verticalInset = notebook.isTaskListExpanded && readingHeight <= 192
            ? (readingHeight < 176 ? 6.0 : 12.0)
            : (readingHeight <= 72 ? 6.0 : (readingHeight < QuickNotesMetrics.idleHeight ? 8.0 : QuickNotesMetrics.inset))
        let contentHeight = max(0, readingHeight - 2 * verticalInset)
        let dividerPadding = notebook.isTaskListExpanded && readingHeight <= 192
            ? (readingHeight < 176 ? 4.0 : 6.0) : 8.0
        let firstTaskHeight = visibleTasks.first.map {
            SidebarNotebook.taskRowHeight($0.body,
                width: width - 2 * QuickNotesMetrics.inset - QuickNotesMetrics.actionSide - QuickNotesMetrics.taskGap)
        } ?? 0
        // Reserve the actual first row, including wrapped text, before assigning
        // the note's reading area. A bounded long row can still scroll; the
        // common two-line task must not be cut to a one-line viewport.
        let taskViewportCapacity = max(QuickNotesMetrics.actionSide,
            contentHeight - QuickNotesMetrics.actionGap - QuickNotesMetrics.actionSide
                - 2 * dividerPadding - 0.5 - QuickNotesMetrics.actionSide - QuickNotesMetrics.rowGap - 26)
        let firstTaskAllowance = min(firstTaskHeight, taskViewportCapacity)
        let taskAllowance = notebook.isTaskListExpanded
            ? 2 * dividerPadding + 0.5 + QuickNotesMetrics.actionSide
                + (visibleTasks.isEmpty ? 0 : firstTaskAllowance + QuickNotesMetrics.rowGap)
            : 0
        let editorBudget = max(26, contentHeight - QuickNotesMetrics.actionGap
            - QuickNotesMetrics.actionSide - taskAllowance)
        let requestedEditorHeight = notebook.activeRecord.map {
            notebook.sidebarEditorHeight($0.body, width: width - 2 * QuickNotesMetrics.inset)
        } ?? 44
        let editorHeight = min(requestedEditorHeight, editorBudget)
        if !notebook.readable {
            ScrollView { NotebookSaveStatus(notebook: notebook) }.padding(QuickNotesMetrics.inset)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                if let note = notebook.activeRecord {
                    noteEditor(note, availableHeight: editorHeight)
                } else {
                    startButton(paper: editorHeight >= 44)
                        .frame(height: editorHeight, alignment: .topLeading)
                }
                actionRow.padding(.top, QuickNotesMetrics.actionGap)
                if notebook.isTaskListExpanded {
                    taskDivider(verticalPadding: dividerPadding)
                    taskList(width: width)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
                if notebook.issue != nil { NotebookSaveStatus(notebook: notebook).padding(.top, 5) }
            }
            .padding(.horizontal, QuickNotesMetrics.inset)
            .padding(.vertical, verticalInset)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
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

    private func taskDivider(verticalPadding: Double) -> some View {
        Rectangle().fill(secondary.opacity(0.16)).frame(height: 0.5)
            .padding(.vertical, verticalPadding).accessibilityHidden(true)
    }

    private func noteEditor(_ note: SidebarNotebook.Record, availableHeight: Double) -> some View {
        NotebookTextEditor(text: Binding(get: { notebook.records.first { $0.id == note.id }?.body ?? "" },
            set: { notebook.markBoardInUse(); calculationResult = nil; _ = notebook.updateRecord(note.id, body: $0) }), identifier: "quick-notes-editor",
            fontSize: QuickNotesMetrics.bodySize, lineSpacing: QuickNotesMetrics.bodySpacing,
            foreground: SidebarTextColor.primary,
            focusRequest: noteFocus, contextMenuActions: noteActions(note))
            .id(note.id)
            .frame(height: availableHeight)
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
                if notebook.convertRecord(note.id, to: .task) {
                    calculationResult = nil
                    if notebook.isTaskListExpanded { focusedTask = note.id; taskFocus += 1 }
                    else { conversionFeedback = true }
                }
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

    private func taskList(width: Double) -> some View {
        VStack(alignment: .leading, spacing: QuickNotesMetrics.rowGap) {
            if !visibleTasks.isEmpty {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: QuickNotesMetrics.rowGap) {
                            ForEach(visibleTasks) { item in
                                taskRow(item, width: width).id(item.id)
                            }
                        }
                        .overlayScrollbars()
                    }
                    .scrollIndicators(.automatic)
                    .accessibilityIdentifier("quick-notes-tasks")
                    .onChange(of: taskFocus) { _, _ in
                        if let id = focusedTask {
                            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                                proxy.scrollTo(id, anchor: .bottom)
                            }
                        }
                    }
                }
            }
            Button(action: addTask) {
                HStack(spacing: QuickNotesMetrics.taskGap) {
                    Image(systemName: "plus").font(.system(size: 11, weight: .regular))
                        .frame(width: QuickNotesMetrics.actionSide, height: QuickNotesMetrics.actionSide)
                    Text("添加待办").font(.system(size: QuickNotesMetrics.taskSize))
                    Spacer(minLength: 0)
                }
                .foregroundStyle(secondary).contentShape(Rectangle())
            }
            .buttonStyle(QuickNotesControlStyle())
            .accessibilityLabel("添加待办").accessibilityIdentifier("quick-notes-add-task")
            .frame(height: QuickNotesMetrics.actionSide)
        }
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
                set: { notebook.markBoardInUse(); _ = notebook.updateRecord(item.id, body: $0) }),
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
            if conversionFeedback && !notebook.isTaskListExpanded {
                Text("已转为待办").font(.caption).foregroundStyle(secondary)
                    .lineLimit(1).accessibilityIdentifier("quick-notes-conversion-feedback")
            } else if let result = calculationResult {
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
            smallButton(notebook.isTaskListExpanded ? "收起待办" : "展开待办",
                symbol: "checklist", id: "quick-notes-toggle-tasks", selected: notebook.isTaskListExpanded) {
                    NotebookTextEditor.finishMarkedText()
                    notebook.toggleTaskList()
                    focusedTask = nil
                    conversionFeedback = false
                }
                .accessibilityValue(notebook.isTaskListExpanded ? "已展开" : "已收起")
            smallButton("新建记录", symbol: "plus", id: "quick-notes-new", action: newNote)
        }
    }

    private func smallButton(_ label: String, symbol: String, id: String, selected: Bool = false,
                             action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 13, weight: .regular))
                .foregroundStyle(selected ? Color(nsColor: SidebarTextColor.primary) : secondary)
                .frame(width: QuickNotesMetrics.actionSide, height: QuickNotesMetrics.actionSide).contentShape(Rectangle())
                .background {
                    if selected {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(secondary.opacity(0.07))
                    }
                }
        }.buttonStyle(QuickNotesControlStyle()).help(label).accessibilityLabel(label).accessibilityIdentifier(id)
    }

    private func newNote() {
        NotebookTextEditor.finishMarkedText()
        if notebook.beginNote() != nil {
            notebook.markBoardInUse()
            noteFocus += 1; focusedTask = nil; calculationResult = nil; conversionFeedback = false
        }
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
