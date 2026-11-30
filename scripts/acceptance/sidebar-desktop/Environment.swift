import AppKit
import CoreGraphics
import ImageIO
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
    func mainScreen() -> NSScreen? {
        NSScreen.screens.first {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == display
        }
    }
    func imageDetails(_ url: URL) -> [String: Any] {
        let readable = url.isFileURL && FileManager.default.isReadableFile(atPath: url.path)
        var details: [String: Any] = ["url": url.absoluteString, "path": url.path, "readable": readable]
        if readable, let source = CGImageSourceCreateWithURL(url as CFURL, nil),
           let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any] {
            details["width"] = properties[kCGImagePropertyPixelWidth as String]
            details["height"] = properties[kCGImagePropertyPixelHeight as String]
            details["imageCount"] = CGImageSourceGetCount(source)
        }
        return details
    }
    func encodedOptions(_ options: [NSWorkspace.DesktopImageOptionKey: Any]) -> [String: Any] {
        var encoded: [String: Any] = [:]
        for (key, value) in options {
            if let color = value as? NSColor, let rgb = color.usingColorSpace(.deviceRGB) {
                encoded[key.rawValue] = ["colorRGBA": [rgb.redComponent, rgb.greenComponent,
                                                       rgb.blueComponent, rgb.alphaComponent]]
            } else if let number = value as? NSNumber {
                encoded[key.rawValue] = number
            } else if let string = value as? String {
                encoded[key.rawValue] = string
            } else {
                encoded[key.rawValue] = ["unsupportedType": String(describing: type(of: value))]
            }
        }
        return encoded
    }
    func decodedOptions(_ data: Data) throws -> [NSWorkspace.DesktopImageOptionKey: Any] {
        guard let encoded = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NSError(domain: "NativeEnvironment", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "Desktop image options must be a JSON object."])
        }
        var options: [NSWorkspace.DesktopImageOptionKey: Any] = [:]
        for (key, value) in encoded {
            if let dictionary = value as? [String: Any] {
                guard let rgba = dictionary["colorRGBA"] as? [Double], rgba.count == 4 else {
                    throw NSError(domain: "NativeEnvironment", code: 2,
                                  userInfo: [NSLocalizedDescriptionKey: "Unsupported desktop image option: \(key)"])
                }
                options[.init(rawValue: key)] = NSColor(deviceRed: CGFloat(rgba[0]), green: CGFloat(rgba[1]),
                                                       blue: CGFloat(rgba[2]), alpha: CGFloat(rgba[3]))
            } else {
                options[.init(rawValue: key)] = value
            }
        }
        return options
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
        // An app-scoped mode disappears as soon as this short-lived helper exits.
        // A login-session transaction survives the helper, without changing the saved configuration.
        var configuration: CGDisplayConfigRef?
        let begin = CGBeginDisplayConfiguration(&configuration)
        result["beginConfigurationResult"] = begin.rawValue
        var code = begin
        if begin == .success {
            let configure = CGConfigureDisplayWithDisplayMode(configuration, display, mode, nil)
            result["configureModeResult"] = configure.rawValue
            if configure == .success {
                code = CGCompleteDisplayConfiguration(configuration, .forSession)
                result["completeConfigurationResult"] = code.rawValue
            } else {
                result["cancelConfigurationResult"] = CGCancelDisplayConfiguration(configuration).rawValue
                code = configure
            }
        }
        result["setModeID"] = requested
        result["configurationScope"] = "currentLoginSession"
        result["setModeResult"] = code.rawValue
        status = code == .success ? 0 : 1
    } else if CommandLine.arguments.count > 1, CommandLine.arguments[1] == "set-wallpaper" {
        guard ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] == "true",
              (3...4).contains(CommandLine.arguments.count), let screen = mainScreen() else {
            fputs("Wallpaper mutation requires GITHUB_ACTIONS=true, a file path, and an active main screen.\n", stderr)
            exit(2)
        }
        let url = URL(fileURLWithPath: CommandLine.arguments[2])
        do {
            guard FileManager.default.isReadableFile(atPath: url.path) else {
                throw NSError(domain: "NativeEnvironment", code: 3,
                              userInfo: [NSLocalizedDescriptionKey: "Desktop image file is not readable."])
            }
            let options: [NSWorkspace.DesktopImageOptionKey: Any]
            if CommandLine.arguments.count == 4 {
                options = try decodedOptions(Data(CommandLine.arguments[3].utf8))
            } else {
                options = [.imageScaling: NSImageScaling.scaleProportionallyUpOrDown.rawValue,
                           .allowClipping: true, .fillColor: NSColor.black]
            }
            try NSWorkspace.shared.setDesktopImageURL(url, for: screen, options: options)
            result["setWallpaperURL"] = url.absoluteString
            result["setWallpaperResult"] = "success"
        } catch {
            result["setWallpaperResult"] = "failure"
            result["setWallpaperError"] = error.localizedDescription
            status = 1
        }
    }
    if let current = CGDisplayCopyDisplayMode(display) { result["currentMode"] = describe(current) }
    let bounds = CGDisplayBounds(display)
    result["displayBounds"] = ["x": bounds.minX, "y": bounds.minY, "width": bounds.width, "height": bounds.height]
    if let screen = mainScreen() {
        result["screenFrame"] = ["x": screen.frame.minX, "y": screen.frame.minY,
                                 "width": screen.frame.width, "height": screen.frame.height]
        result["backingScale"] = screen.backingScaleFactor
        if let url = NSWorkspace.shared.desktopImageURL(for: screen) {
            result["wallpaper"] = imageDetails(url)
        } else {
            result["wallpaper"] = NSNull()
        }
        result["wallpaperOptions"] = encodedOptions(NSWorkspace.shared.desktopImageOptions(for: screen) ?? [:])
    }
    // Inventory comes from the OS installation; no generated backgrounds or external downloads.
    if CommandLine.arguments.count > 1, CommandLine.arguments[1] == "inventory" {
        let root = URL(fileURLWithPath: "/System/Library/Desktop Pictures", isDirectory: true)
        var urls = [URL(fileURLWithPath: "/System/Library/CoreServices/DefaultDesktop.heic")]
        if let items = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil,
                                                      options: [.skipsHiddenFiles]) {
            for case let url as URL in items {
                if ["heic", "jpg", "jpeg", "png"].contains(url.pathExtension.lowercased()),
                   !url.path.lowercased().contains("solid colors") {
                    urls.append(url)
                }
            }
        }
        result["wallpaperCandidates"] = Array(Set(urls)).sorted { $0.path < $1.path }.map(imageDetails)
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
