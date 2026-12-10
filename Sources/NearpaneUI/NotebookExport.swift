import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum NotebookExport {
    /// Immutable content from the same projection the repository displays. Dates
    /// are stored writing-session dates, never recalculated from export time.
    struct Snapshot: Sendable {
        struct DateMarker: Sendable {
            let offset: Int
            let title: String
        }

        let body: String
        let dateMarkers: [DateMarker]

        init(body: String, dateMarkers: [DateMarker]) {
            self.body = body
            self.dateMarkers = dateMarkers
        }

        @MainActor init(notebook: SidebarNotebook) {
            body = notebook.continuousText
            dateMarkers = notebook.documentDateMarkers.map { .init(offset: $0.offset, title: $0.title) }
        }

        var plainText: String {
            guard !body.isEmpty else { return "" }
            let source = body as NSString
            var output = ""
            output.reserveCapacity(body.utf8.count + dateMarkers.count * 18)
            var cursor = 0
            for marker in dateMarkers {
                guard marker.offset >= cursor, marker.offset <= source.length else { continue }
                output.append(source.substring(with: NSRange(location: cursor, length: marker.offset - cursor)))
                if !output.isEmpty {
                    if !output.hasSuffix("\n") { output.append("\n") }
                    output.append("\n")
                }
                output.append("[" + marker.title + "]\n")
                cursor = marker.offset
            }
            output.append(source.substring(from: cursor))
            return output
        }
    }

    @MainActor static func export(notebook: SidebarNotebook, window: NSWindow?) {
        guard notebook.readable else { return }
        NotebookTextEditor.finishMarkedText()
        let panel = NSSavePanel()
        panel.title = "导出记事本"
        panel.prompt = "导出"
        panel.allowedContentTypes = [.plainText]
        panel.allowsOtherFileTypes = false
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.nameFieldStringValue = "Nearpane 记事本.txt"

        let completion: @MainActor @Sendable (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let url = panel.url else { return }
            // Capture the latest accepted text when the user confirms the file.
            // Export never submits an edit, changes dates or restarts a session.
            let snapshot = Snapshot(notebook: notebook)
            Task { @MainActor in
                do {
                    try await Task.detached(priority: .userInitiated) {
                        try Data(snapshot.plainText.utf8).write(to: url, options: .atomic)
                    }.value
                } catch {
                    if let window, window.isVisible {
                        NSAlert(error: error).beginSheetModal(for: window) { _ in }
                    } else {
                        NSApp.presentError(error)
                    }
                }
            }
        }
        if let window { panel.beginSheetModal(for: window, completionHandler: completion) }
        else { panel.begin(completionHandler: completion) }
    }
}

/// The repository owns this entry; it is never mounted in the sidebar.
struct NotebookExportButton: View {
    let notebook: SidebarNotebook

    var body: some View {
        Button {
            NotebookExport.export(notebook: notebook, window: NSApp.keyWindow ?? NSApp.mainWindow)
        } label: {
            Image(systemName: "square.and.arrow.up").warehouseToolTarget()
        }
        .buttonStyle(.borderless)
        .help("导出记事本…")
        .accessibilityLabel("导出记事本")
        .accessibilityIdentifier("notebook-export")
        .disabled(!notebook.readable)
    }
}
