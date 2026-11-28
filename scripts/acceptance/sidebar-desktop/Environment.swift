import AppKit
import CoreGraphics
import Darwin

// Read-only by default. Display mutations are restricted to disposable Actions runners.
MainActor.assumeIsolated {
    let display = CGMainDisplayID()
    let modes = CGDisplayCopyAllDisplayModes(display,
        [kCGDisplayShowDuplicateLowResolutionModes as String: true] as CFDictionary) as? [CGDisplayMode] ?? []
    func describe(_ mode: CGDisplayMode) -> [String: Any] {
        ["id": mode.ioDisplayModeID, "width": mode.width, "height": mode.height,
         "pixelWidth": mode.pixelWidth, "pixelHeight": mode.pixelHeight, "refreshRate": mode.refreshRate]
    }
    var result: [String: Any] = ["displayID": display, "availableModes": modes.map(describe)]
    var status: Int32 = 0
    if CommandLine.arguments.count > 1, CommandLine.arguments[1] == "set" {
        guard ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] == "true",
              CommandLine.arguments.count == 3,
              let requested = UInt32(CommandLine.arguments[2]),
              let mode = modes.first(where: { $0.ioDisplayModeID == requested }) else {
            fputs("Display mutation requires GITHUB_ACTIONS=true and an available mode ID.\n", stderr)
            exit(2)
        }
        let code = CGDisplaySetDisplayMode(display, mode, nil)
        result["setModeID"] = requested
        result["setModeResult"] = code.rawValue
        status = code == .success ? 0 : 1
    }
    if let current = CGDisplayCopyDisplayMode(display) { result["currentMode"] = describe(current) }
    let bounds = CGDisplayBounds(display)
    result["displayBounds"] = ["x": bounds.minX, "y": bounds.minY, "width": bounds.width, "height": bounds.height]
    if let screen = NSScreen.screens.first(where: {
        ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == display
    }) {
        result["screenFrame"] = ["x": screen.frame.minX, "y": screen.frame.minY,
                                 "width": screen.frame.width, "height": screen.frame.height]
        result["backingScale"] = screen.backingScaleFactor
    }
    result["reduceTransparency"] = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
    result["increaseContrast"] = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
    result["reduceMotion"] = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    do {
        let data = try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys])
        FileHandle.standardOutput.write(data)
        FileHandle.standardOutput.write(Data("\n".utf8))
    } catch { fputs("Unable to encode native environment.\n", stderr); exit(3) }
    exit(status)
}
