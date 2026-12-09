// A small external acceptance controller, not a product browser transport.
// xcrun swiftc chrome-owned-draft.swift -o chrome-owned-draft
// Reads one JSON request file. Only create can establish an owned window/tab;
// later calls bind that receipt and PID birth. Existing page content is never read.
// Chrome's installed scripting.sdef defines the event/property codes below.
import AppKit
import Carbon
import Foundation

struct Failure: Error { let reason: String; init(_ reason: String) { self.reason = reason } }
func code(_ string: String) -> UInt32 { string.utf8.reduce(0) { ($0 << 8) | UInt32($1) } }
func object(_ kind: String, _ form: String, _ key: NSAppleEventDescriptor,
            in owner: NSAppleEventDescriptor = .null()) throws -> NSAppleEventDescriptor {
    let record = NSAppleEventDescriptor.record()
    record.setDescriptor(.init(typeCode: code(kind)), forKeyword: code("want"))
    record.setDescriptor(.init(enumCode: code(form)), forKeyword: code("form"))
    record.setDescriptor(key, forKeyword: code("seld"))
    record.setDescriptor(owner, forKeyword: code("from"))
    guard let result = record.coerce(toDescriptorType: code("obj ")) else { throw Failure("object specifier") }
    return result
}
func property(_ name: String, of owner: NSAppleEventDescriptor = .null()) throws -> NSAppleEventDescriptor {
    try object("prop", "prop", .init(typeCode: code(name)), in: owner)
}
func emit(_ value: [String: Any]) {
    let bytes = try! JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])
    print(String(decoding: bytes, as: UTF8.self))
}
let args = CommandLine.arguments
guard args.count == 2,
      let input = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: args[1]))) as? [String: Any],
      let pid = input["pid"] as? Int32, pid > 1, let operation = input["operation"] as? String,
      let app = NSRunningApplication(processIdentifier: pid), app.bundleIdentifier == "com.google.Chrome",
      app.bundleURL?.resolvingSymlinksInPath().path == "/Applications/Google Chrome.app"
else { emit(["error": "Selected Chrome identity unavailable"]); exit(2) }
func birth() throws -> [UInt64] {
    var info = proc_bsdinfo()
    let size = Int32(MemoryLayout.size(ofValue: info))
    guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size, info.pbi_pid == UInt32(pid),
          info.pbi_uid == getuid() else { throw Failure("Chrome process identity changed") }
    return [info.pbi_start_tvsec, info.pbi_start_tvusec]
}
let originalBirth = try birth()
let target = NSAppleEventDescriptor(processIdentifier: pid)
func send(_ suite: String, _ event: String, _ parameters: [String: NSAppleEventDescriptor]) throws -> NSAppleEventDescriptor {
    guard try birth() == originalBirth else { throw Failure("Chrome PID was reused") }
    let request = NSAppleEventDescriptor(eventClass: code(suite), eventID: code(event),
        targetDescriptor: target, returnID: -1, transactionID: 0)
    for (key, value) in parameters { request.setParam(value, forKeyword: code(key)) }
    let reply = try request.sendEvent(options: [.waitForReply, .neverInteract,
        .init(rawValue: UInt(kAEDoNotPromptForUserConsent))], timeout: 6)
    if let error = reply.paramDescriptor(forKeyword: code("errn")), error.int32Value != 0 {
        throw NSError(domain: NSOSStatusErrorDomain, code: Int(error.int32Value), userInfo: [
            NSLocalizedDescriptionKey: reply.paramDescriptor(forKeyword: code("errs"))?.stringValue ?? "Apple Event rejected"])
    }
    return reply.paramDescriptor(forKeyword: code("----")) ?? .null()
}
func get(_ value: NSAppleEventDescriptor) throws -> NSAppleEventDescriptor {
    try send("core", "getd", ["----": value])
}
func identifier(_ owner: NSAppleEventDescriptor) throws -> String {
    guard let value = try get(property("ID  ", of: owner)).stringValue,
          let number = Int64(value), number > 0 else { throw Failure("No absolute native identity") }
    return value
}
var createdWindow: NSAppleEventDescriptor?
do {
    let permission = AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, false)
    if operation == "probe" {
        emit(["pid": pid, "birth": originalBirth, "automationStatus": permission,
              "consentRequested": false, "pageContentRead": false]); exit(permission == 0 ? 0 : 3)
    }
    guard permission == 0 else { throw Failure("Existing Automation permission unavailable: \(permission)") }
    guard let statePath = input["statePath"] as? String, statePath.hasPrefix("/") else { throw Failure("Missing owned receipt") }
    let stateURL = URL(fileURLWithPath: statePath)
    if operation == "create" {
        guard !FileManager.default.fileExists(atPath: statePath) else { throw Failure("Receipt already exists") }
        let window = try send("core", "crel", ["kocl": .init(typeCode: code("cwin"))])
        createdWindow = window
        let windowID = try identifier(window)
        let tab = try get(property("acTa", of: window)), tabID = try identifier(tab)
        let state: [String: Any] = ["pid": pid, "birth": originalBirth, "windowID": windowID, "tabID": tabID,
                                  "nonce": UUID().uuidString, "createdUTC": ISO8601DateFormatter().string(from: Date())]
        try JSONSerialization.data(withJSONObject: state, options: [.prettyPrinted, .sortedKeys])
            .write(to: stateURL, options: .withoutOverwriting)
        // Check JavaScript permission only in this newly-created tab. No security
        // preference changes or alternate transport after a browser refusal.
        _ = try send("CrSu", "ExJa", ["----": tab, "JvSc": .init(string: "JSON.stringify({ownedNewTab:true})")])
        _ = try send("core", "setd", ["----": property("URL ", of: tab),
                                      "data": .init(string: "https://chatgpt.com/?temporary-chat=true")])
        _ = app.activate(options: [])
        emit(state); exit(0)
    }
    guard let state = try JSONSerialization.jsonObject(with: Data(contentsOf: stateURL)) as? [String: Any],
          state["pid"] as? Int32 == pid, state["birth"] as? [UInt64] == originalBirth,
          let windowID = state["windowID"] as? String, let tabID = state["tabID"] as? String
    else { throw Failure("Owned receipt no longer identifies Chrome") }
    let window = try object("cwin", "ID  ", .init(string: windowID))
    let tab = try object("CrTb", "ID  ", .init(string: tabID), in: window)
    guard try identifier(window) == windowID, try identifier(tab) == tabID else { throw Failure("Owned tab disappeared") }
    if operation == "close" {
        // Close exactly our tab, preserving any tabs a user may have added.
        // Chrome closes its window as well when this was its final tab.
        _ = try send("core", "clos", ["----": tab])
        var windowGone = false
        do { _ = try identifier(window) }
        catch { windowGone = [-1728, -1719].contains((error as NSError).code) }
        emit(["closedOwnedWindow": windowGone, "closedOwnedTab": true,
              "windowID": windowID, "tabID": tabID]); exit(0)
    }
    guard operation == "evaluate", let scriptPath = input["scriptPath"] as? String else { throw Failure("Unknown operation") }
    let url = try get(property("URL ", of: tab)).stringValue ?? ""
    guard let address = URL(string: url), address.scheme == "https", address.host == "chatgpt.com",
          address.path == "/" || address.path.isEmpty else { throw Failure("Owned page is not the fresh ChatGPT route") }
    if input["focus"] as? Bool == true {
        guard try identifier(get(property("acTa", of: window))) == tabID else { throw Failure("Owned tab is no longer selected") }
        _ = try send("core", "setd", ["----": property("pidx", of: window), "data": .init(int32: 1)])
        _ = app.activate(options: [])
    }
    let script = try String(contentsOfFile: scriptPath, encoding: .utf8)
    let result = try send("CrSu", "ExJa", ["----": tab, "JvSc": .init(string: script)]).stringValue ?? ""
    emit(["pid": pid, "windowID": windowID, "tabID": tabID, "url": url, "result": result])
} catch {
    var closed = false
    if let window = createdWindow {
        do { _ = try send("core", "clos", ["----": window]); closed = true } catch { }
    }
    let ns = error as NSError
    emit(["error": (error as? Failure)?.reason ?? String(ns.localizedDescription.prefix(500)),
          "domain": ns.domain, "code": ns.code, "operation": operation,
          "createdWindowClosedAfterFailure": closed, "consentRequested": false])
    exit(4)
}
