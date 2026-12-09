#!/usr/bin/env python3
"""Temporarily instrument an isolated signed Host checkout for one IME quit trace.

install SOURCE STATE --synthetic-home PATH
restore STATE

This never builds, launches, signs, or selects an input method. STATE must be
outside SOURCE. Runtime logging requires BOTH the exact CFFIXED_USER_HOME
compiled below and NEARPANE_NOTEBOOK_SHUTDOWN_TRACE=1. stderr receives JSONL.
Restore checks every instrumented digest before touching any source file.
"""

import argparse
import hashlib
import json
from pathlib import Path


TRACE_SOURCE = r'''import AppKit
import Foundation

// Temporary diagnostic source, installed/restored by trace-notebook-shutdown.py.
// This file is not part of a production source commit or release candidate.
@MainActor public enum NotebookShutdownTrace {
    private static weak var lastMarkedEditor: NSTextView?
    private static var latestDurableText: String?
    private static var eventCount = 0

    private static var enabled: Bool {
        let environment = ProcessInfo.processInfo.environment
        return environment["NEARPANE_NOTEBOOK_SHUTDOWN_TRACE"] == "1"
            && environment["CFFIXED_USER_HOME"] == __SYNTHETIC_HOME__
    }

    private static func identity(_ object: AnyObject?) -> String {
        guard let object else { return "nil" }
        return String(describing: ObjectIdentifier(object))
    }

    private static func native(_ editor: NSTextView) -> [String: Any] {
        let range = editor.markedRange()
        return ["id": identity(editor), "type": String(describing: type(of: editor)),
            "identifier": editor.accessibilityIdentifier() ?? "", "window": identity(editor.window),
            "windowIsKey": editor.window?.isKeyWindow == true,
            "isFirstResponder": editor.window?.firstResponder === editor,
            "inputSource": editor.inputContext?.selectedKeyboardInputSource ?? "",
            "marked": editor.hasMarkedText(), "markedLocation": range.location, "markedLength": range.length,
            "utf16": editor.string.utf16.count, "text": editor.string,
            "delegate": editor.delegate.map { String(describing: type(of: $0)) } ?? "nil"]
    }

    public static func record(_ stage: String, editor: NSTextView? = nil,
                              modelText: String? = nil, dirty: Bool? = nil, input: String? = nil) {
        guard enabled, eventCount < 256 else { return }
        eventCount += 1
        if let editor, editor.hasMarkedText() { lastMarkedEditor = editor }
        if let modelText, dirty == false { latestDurableText = modelText }
        let key = NSApp?.keyWindow
        var row: [String: Any] = ["event": eventCount, "stage": stage,
            "uptime": ProcessInfo.processInfo.systemUptime, "pid": ProcessInfo.processInfo.processIdentifier,
            "active": NSApp?.isActive == true, "keyWindow": identity(key),
            "mainWindow": identity(NSApp?.mainWindow), "firstResponder": identity(key?.firstResponder),
            "firstResponderType": key?.firstResponder.map { String(describing: type(of: $0)) } ?? "nil"]
        if let focused = key?.firstResponder as? NSTextView { row["focused"] = native(focused) }
        if let editor { row["native"] = native(editor) }
        if let lastMarkedEditor { row["lastMarked"] = native(lastMarkedEditor) }
        if let modelText { row["modelUTF16"] = modelText.utf16.count; row["modelText"] = modelText }
        if let dirty { row["modelDirty"] = dirty }
        // This is the model whose persistence completion has been acknowledged,
        // not an extra disk read/checkpoint that could alter the observed race.
        if let latestDurableText {
            row["acknowledgedDurableUTF16"] = latestDurableText.utf16.count
            row["acknowledgedDurableText"] = latestDurableText
        }
        if let input { row["input"] = input }
        guard var bytes = try? JSONSerialization.data(withJSONObject: row, options: [.sortedKeys]) else { return }
        bytes.append(0x0A)
        try? FileHandle.standardError.write(contentsOf: bytes)
    }
}

extension EmbeddedModules {
    @MainActor public func traceNotebookShutdown(_ stage: String) {
        NotebookShutdownTrace.record(stage, modelText: notebook.continuousText, dirty: notebook.hasUnsavedChanges)
    }
}
'''


def digest(data):
    return hashlib.sha256(data).hexdigest()


def replace_once(text, old, new, name):
    count = text.count(old)
    if count != 1:
        raise RuntimeError(f"{name}: expected one anchor, found {count}; no source files changed")
    return text.replace(old, new, 1)


def instrument(source, synthetic_home):
    editor_path = "Sources/NearpaneUI/NotebookTextEditor.swift"
    modules_path = "Sources/NearpaneUI/EmbeddedModules.swift"
    app_path = "Sources/NearpaneHost/NearpaneApp.swift"
    originals = {path: (source / path).read_bytes() for path in [editor_path, modules_path, app_path]}
    editor = originals[editor_path].decode()
    replacements = [
        ('    @MainActor static func finishMarkedText(matching acceptsIdentifier: (String) -> Bool = { _ in true }) {\n',
         '        NotebookShutdownTrace.record("finishMarkedText.lookup")\n'),
        ('    @MainActor private static func finishNativeEditing(_ editor: NSTextView, coordinator: Coordinator) {\n',
         '        NotebookShutdownTrace.record("finishNative.before", editor: editor, modelText: coordinator.parent.text)\n'
         '        defer { NotebookShutdownTrace.record("finishNative.after", editor: editor, modelText: coordinator.parent.text) }\n'),
        ('    static func dismantleNSView(_ scroll: NSScrollView, coordinator: Coordinator) {\n        guard let editor = scroll.documentView as? NSTextView else { return }\n',
         '        NotebookShutdownTrace.record("dismantle.before", editor: editor, modelText: coordinator.parent.text)\n'
         '        defer { NotebookShutdownTrace.record("dismantle.after", editor: editor, modelText: coordinator.parent.text) }\n'),
        ('        override func insertText(_ insertString: Any, replacementRange: NSRange) {\n',
         '            NotebookShutdownTrace.record("insert.before", editor: self, input: (insertString as? NSAttributedString)?.string ?? (insertString as? String))\n'
         '            defer { NotebookShutdownTrace.record("insert.after", editor: self, modelText: (delegate as? Coordinator)?.parent.text) }\n'),
        ('        override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {\n',
         '            NotebookShutdownTrace.record("mark.before", editor: self, input: (string as? NSAttributedString)?.string ?? (string as? String))\n'
         '            defer { NotebookShutdownTrace.record("mark.after", editor: self, modelText: (delegate as? Coordinator)?.parent.text) }\n'),
        ('        override func unmarkText() {\n',
         '            NotebookShutdownTrace.record("unmark.before", editor: self)\n'
         '            defer { NotebookShutdownTrace.record("unmark.after", editor: self, modelText: (delegate as? Coordinator)?.parent.text) }\n'),
        ('        override func resignFirstResponder() -> Bool {\n',
         '            NotebookShutdownTrace.record("resign.before", editor: self)\n'
         '            defer { NotebookShutdownTrace.record("resign.after", editor: self, modelText: (delegate as? Coordinator)?.parent.text) }\n'),
    ]
    for anchor, added in replacements:
        editor = replace_once(editor, anchor, anchor + added, editor_path)
    modules = originals[modules_path].decode()
    modules = replace_once(modules,
        '        NotebookTextEditor.finishMarkedText()\n        return notebook.finishSavingSynchronously()\n',
        '        traceNotebookShutdown("flush.sync.before")\n'
        '        NotebookTextEditor.finishMarkedText()\n'
        '        let saved = notebook.finishSavingSynchronously()\n'
        '        traceNotebookShutdown("flush.sync.after")\n'
        '        return saved\n', modules_path)
    modules = replace_once(modules,
        '        NotebookTextEditor.finishMarkedText()\n        return await notebook.finishSaving()\n',
        '        traceNotebookShutdown("flush.async.before")\n'
        '        NotebookTextEditor.finishMarkedText()\n'
        '        let saved = await notebook.finishSaving()\n'
        '        traceNotebookShutdown("flush.async.after")\n'
        '        return saved\n', modules_path)
    app = originals[app_path].decode()
    anchor = '    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {\n'
    app = replace_once(app, anchor, anchor + '        modules?.traceNotebookShutdown("terminate.sync")\n', app_path)
    anchor = '        terminationTask = Task {\n'
    app = replace_once(app, anchor, anchor + '            modules?.traceNotebookShutdown("terminate.task")\n', app_path)
    anchor = '            sender.reply(toApplicationShouldTerminate: true)\n'
    app = replace_once(app, anchor, '            modules?.traceNotebookShutdown("terminate.reply")\n' + anchor, app_path)
    literal = '"' + str(synthetic_home).replace('\\', '\\\\').replace('"', '\\"') + '"'
    files = {editor_path: editor.encode(), modules_path: modules.encode(), app_path: app.encode(),
        "Sources/NearpaneUI/NotebookShutdownTrace.swift": TRACE_SOURCE.replace("__SYNTHETIC_HOME__", literal).encode()}
    return originals, files


def install(args):
    source, state = args.source.resolve(), args.state.resolve()
    if state == source or source in state.parents:
        raise RuntimeError("The trace state directory must be outside the source checkout")
    if state.exists():
        raise RuntimeError("The trace state directory already exists; restore or use a new empty path")
    originals, files = instrument(source, args.synthetic_home)
    for path in files.keys() - originals.keys():
        if (source / path).exists():
            raise RuntimeError(f"Refusing to replace existing {path}")
    state.mkdir(parents=True)
    manifest = {"source": str(source), "syntheticHome": str(args.synthetic_home), "files": {}}
    for index, (path, data) in enumerate(files.items()):
        backup = f"{index}.original" if path in originals else None
        if backup:
            (state / backup).write_bytes(originals[path])
        manifest["files"][path] = {"backup": backup, "instrumentedSHA256": digest(data)}
    (state / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")
    for path, data in files.items():
        (source / path).write_bytes(data)
    print(json.dumps({"installed": list(files), "state": str(state),
        "runtime": {"CFFIXED_USER_HOME": str(args.synthetic_home), "NEARPANE_NOTEBOOK_SHUTDOWN_TRACE": "1"}}))


def restore(args):
    state = args.state.resolve()
    manifest = json.loads((state / "manifest.json").read_text())
    source = Path(manifest["source"])
    for path, entry in manifest["files"].items():
        if digest((source / path).read_bytes()) != entry["instrumentedSHA256"]:
            raise RuntimeError(f"{path} changed after instrumentation; refusing to overwrite it")
    for path, entry in manifest["files"].items():
        target = source / path
        if entry["backup"]:
            target.write_bytes((state / entry["backup"]).read_bytes())
        else:
            target.unlink()
    print(json.dumps({"restored": list(manifest["files"]), "source": str(source)}))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    add = commands.add_parser("install")
    add.add_argument("source", type=Path)
    add.add_argument("state", type=Path)
    add.add_argument("--synthetic-home", type=Path, required=True)
    remove = commands.add_parser("restore")
    remove.add_argument("state", type=Path)
    args = parser.parse_args()
    if args.command == "install":
        install(args)
    else:
        restore(args)


if __name__ == "__main__":
    main()
