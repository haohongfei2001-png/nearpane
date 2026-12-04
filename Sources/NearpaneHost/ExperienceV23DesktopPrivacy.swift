#if DEBUG && canImport(RiftletCore)
import AppKit
import CoreGraphics
import CryptoKit
import Darwin
import Foundation
import ImageIO
import Security

/// A bounded native-fixture presentation, never a preference or TCC mutation.
/// Window identity tests run with the Dock visible before entering this scope.
@MainActor enum ExperienceV23DesktopPrivacy {
    private static let errorDomain = "Nearpane.ExperienceV23.DesktopPrivacy"
    private static weak var activeScope: Scope?

    struct PositiveControl {
        let url: URL
        let windowID: Int
        let ownerPID: Int32
        let pixels: [Int]
        let digest: String
        let nonzeroAlpha: Int
        var receipt: [String: Any] {
            ["file": url.lastPathComponent, "windowID": windowID, "ownerPID": ownerPID,
             "pixels": pixels, "sha256": digest, "nonzeroAlpha": nonzeroAlpha,
             "nonce": url.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent,
             "qualifiedBy": "window-1-native-match; same native screencapture -l channel"]
        }
    }

    @MainActor final class Scope {
        private let original: NSApplication.PresentationOptions
        private var restored = false
        fileprivate(set) var receipt: [String: Any] = [:]
        init(original: NSApplication.PresentationOptions) { self.original = original }
        func restore() {
            guard !restored else { return }
            restored = true
            if ExperienceV23DesktopPrivacy.activeScope === self { ExperienceV23DesktopPrivacy.activeScope = nil }
            NSApp.presentationOptions = original
        }
        fileprivate func record(_ proof: [String: Any], key: String = "zeroContributionProofs") {
            var proofs = receipt[key] as? [[String: Any]] ?? []
            proofs.append(proof)
            receipt[key] = proofs
        }
    }

    /// The caller has already passed the real product/native window comparison.
    /// Re-reading its original PNG proves that this exact capture channel can
    /// return visible pixels, so a denied/empty channel cannot certify zero alpha.
    static func qualifyReference(_ url: URL, windowID: Int, ownerPID: Int32, pixels: [Int]) throws -> PositiveControl {
        let data = try Data(contentsOf: url), alpha = try measureAlpha(data)
        guard url.lastPathComponent == "window-1-system-reference.png", windowID > 0,
              ownerPID > 0, ownerPID != getpid(), pixels == [alpha.width, alpha.height],
              alpha.nonzero > 0, alpha.maximum == 255 else {
            throw failure("Native window capture positive control is not readable", detail: [:])
        }
        return .init(url: url, windowID: windowID, ownerPID: ownerPID, pixels: pixels,
                     digest: digest(data), nonzeroAlpha: alpha.nonzero)
    }

    /// The visual phase consumes only the successfully completed core phase's
    /// reference, from this nonce and source commit, with unchanged native bytes.
    static func qualifiedReference(in output: URL) throws -> PositiveControl {
        let value = try JSONSerialization.jsonObject(with: Data(contentsOf: output.appendingPathComponent("receipt.json"))) as? [String: Any]
        guard value?["status"] as? String == "PASS",
              let commit = Bundle.main.object(forInfoDictionaryKey: "NearpaneUnifiedWorkbenchCommit") as? String,
              value?["sourceCommit"] as? String == commit,
              let saved = value?["nativeCapturePositiveControl"] as? [String: Any],
              saved["nonce"] as? String == ProcessInfo.processInfo.environment["NEARPANE_EXPERIENCE_V23"],
              let id = saved["windowID"] as? Int, let pid = (saved["ownerPID"] as? NSNumber)?.int32Value,
              let pixels = saved["pixels"] as? [Int], let expected = saved["sha256"] as? String,
              let checks = value?["checks"] as? [[String: Any]],
              checks.contains(where: { $0["name"] as? String == "window-1-native-match" && $0["passed"] as? Bool == true }) else {
            throw failure("Current core phase did not qualify the native capture positive control", detail: [:])
        }
        let reference = try qualifyReference(output.appendingPathComponent("window-1-system-reference.png"), windowID: id, ownerPID: pid, pixels: pixels)
        guard reference.digest == expected else { throw failure("Native positive control bytes changed", detail: [:]) }
        return reference
    }

    static func begin(positiveControl: PositiveControl, output: URL) async throws -> Scope {
        guard activeScope == nil, CGPreflightScreenCaptureAccess(),
              output.lastPathComponent == "experience-v23",
              output.deletingLastPathComponent().lastPathComponent == ProcessInfo.processInfo.environment["NEARPANE_EXPERIENCE_V23"],
              positiveControl.url.deletingLastPathComponent().standardizedFileURL.resolvingSymlinksInPath().path ==
                output.standardizedFileURL.resolvingSymlinksInPath().path,
              try digest(Data(contentsOf: positiveControl.url)) == positiveControl.digest else {
            throw failure("Scoped fixture/native positive control binding is missing", detail: [:])
        }
        let original = NSApp.presentationOptions
        let scope = Scope(original: original)
        var admitted = false
        defer { if !admitted { scope.restore() } }
        var requested = original
        requested.remove(.autoHideDock)
        requested.insert(.hideDock)
        NSApp.presentationOptions = requested
        NSApp.activate(ignoringOtherApps: true)
        let deadline = ContinuousClock.now.advanced(by: .seconds(6))
        var dock: [[String: Any]] = []
        while ContinuousClock.now < deadline {
            guard let rows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, 0) as? [[String: Any]], !rows.isEmpty else {
                throw failure("WindowServer unavailable while verifying the fixture presentation", detail: [:])
            }
            dock = rows.filter { ($0[kCGWindowLayer as String] as? NSNumber)?.intValue == Int(CGWindowLevelForKey(.dockWindow)) }
            if NSApp.isActive, NSApp.currentSystemPresentationOptions.contains(.hideDock), dock.isEmpty {
                scope.receipt = ["scope": "Owned region/full-screen and visual fixture only; window-selection regression ran with Dock visible",
                    "preferencesChanged": false, "originalPresentationOptions": original.rawValue,
                    "currentSystemPresentationOptions": NSApp.currentSystemPresentationOptions.rawValue,
                    "applicationActive": true, "onscreenDockLayerWindows": 0,
                    "nativeCapturePositiveControl": positiveControl.receipt,
                    "systemMenuScope": "Existing mainMenu/statusBar owners; public cursorWindow layer additionally requires an exact live Apple menu owner, original bounds no larger than twice the measured menu height, and all physically visible pixels inside menu strips",
                    "zeroContributionScope": "Only live Apple-signed screencaptureui, layer 24, stable readable full-display window; a fresh original native PNG must have every alpha sample exactly zero at each pre/post capture guard",
                    "privateProbeImagesRetained": false,
                    "restore": "Caller restores the original application presentation options on every exit"]
                activeScope = scope
                admitted = true
                return scope
            }
            try await Task.sleep(for: .milliseconds(80))
        }
        throw failure("Temporary Dock hiding did not take effect; no protected screenshot was requested",
            detail: ["applicationActive": NSApp.isActive,
                "currentSystemPresentationOptions": NSApp.currentSystemPresentationOptions.rawValue,
                "onscreenDockLayerWindows": dock.map { windowMetadata($0) }])
    }

    /// Keep the actual pointer in the already-qualified system menu strip while
    /// checking an owned full-display capture. This adds no surface exemption:
    /// every cursor-layer row must still pass the existing live-owner, size and
    /// menu-only bounds rule. The fixture caller restores its original pointer.
    static func parkPointerForOwnedCapture(on screen: NSScreen) async throws {
        guard let scope = activeScope else { throw failure("No active owned capture scope", detail: [:]) }
        let height = max(screen.frame.maxY - screen.visibleFrame.maxY,
            max(NSApp.mainMenu?.menuBarHeight ?? 0, NSStatusBar.system.thickness))
        guard height.isFinite, height > 0, height < screen.frame.height else {
            throw failure("No measured system menu strip for the pointer", detail: [:])
        }
        let point = NSPoint(x: screen.frame.minX + min(80, screen.frame.width / 2),
                            y: screen.frame.maxY - height / 2)
        guard await UnifiedWorkbenchAcceptance.movePointer(to: point) else {
            throw failure("The pointer did not reach the measured menu strip", detail: [:])
        }
        let deadline = ContinuousClock.now.advanced(by: .seconds(1))
        while ContinuousClock.now < deadline {
            if let rows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, 0) as? [[String: Any]],
               hypot(NSEvent.mouseLocation.x - point.x, NSEvent.mouseLocation.y - point.y) <= 1,
               rows.filter({ ($0[kCGWindowLayer as String] as? NSNumber)?.intValue == Int(CGWindowLevelForKey(.cursorWindow)) })
                   .allSatisfy { allowsSystemMenuWindow($0) } {
                scope.record(["point": NSStringFromPoint(point), "screenFrame": NSStringFromRect(screen.frame),
                    "measuredMenuHeight": height, "surfaceAdmissionRulesUnchanged": true], key: "pointerParkingProofs")
                return
            }
            try await Task.sleep(for: .milliseconds(40))
        }
        throw failure("The cursor surface did not settle inside the qualified menu strip", detail: [:])
    }

    /// A system surface is not exempt merely because of its owner name or layer.
    /// Every physically visible part must fit inside a real menu strip. The
    /// cursor layer also requires a small original footprint and an exact live
    /// Apple menu owner; our own PID is sufficient only at menu/status levels.
    static func allowsSystemMenuWindow(_ row: [String: Any]) -> Bool {
        guard let scope = activeScope, NSApp.isActive, NSApp.currentSystemPresentationOptions.contains(.hideDock),
              let layer = (row[kCGWindowLayer as String] as? NSNumber)?.intValue,
              [NSWindow.Level.mainMenu.rawValue, NSWindow.Level.statusBar.rawValue, Int(CGWindowLevelForKey(.cursorWindow))].contains(layer),
              let pid = (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value, pid > 0,
              let frame = bounds(row), frame.width > 0, frame.height > 0,
              let primary = NSScreen.screens.first else { return false }
        let appKit = CGRect(x: frame.minX, y: primary.frame.maxY - frame.maxY, width: frame.width, height: frame.height)
        let measuredMenuHeight = max(NSApp.mainMenu?.menuBarHeight ?? 0, NSStatusBar.system.thickness)
        guard measuredMenuHeight.isFinite, measuredMenuHeight > 0 else { return false }
        let cursorLayer = layer == Int(CGWindowLevelForKey(.cursorWindow))
        if cursorLayer, (frame.width > 2 * measuredMenuHeight || frame.height > 2 * measuredMenuHeight) { return false }
        var visible: [[String: Any]] = []
        for screen in NSScreen.screens {
            let part = appKit.intersection(screen.frame)
            guard !part.isNull, part.width > 0, part.height > 0 else { continue }
            let height = max(screen.frame.maxY - screen.visibleFrame.maxY, measuredMenuHeight)
            guard height > 0, height < screen.frame.height else { return false }
            let strip = CGRect(x: screen.frame.minX, y: screen.frame.maxY - height, width: screen.frame.width, height: height)
            guard strip.contains(part) else { return false }
            visible.append(["screenFrame": NSStringFromRect(screen.frame), "visibleRect": NSStringFromRect(part),
                            "menuStrip": NSStringFromRect(strip), "coordinates": "AppKit global points"])
        }
        guard !visible.isEmpty, (!cursorLayer && pid == getpid()) || verifiedAppleMenuOwner(pid) else { return false }
        var proof = windowMetadata(row)
        proof["visibleDisplayIntersections"] = visible
        proof["qualification"] = cursorLayer ? "Exact live Apple menu owner; public cursorWindow layer; bounded menu-only footprint" : "Existing menu/status layer and owner rule; all physically visible pixels inside menu strips"
        scope.record(proof, key: "allowedMenuSurfaceProofs")
        return true
    }

    static func verifiedAppleMenuOwner(_ pid: pid_t) -> Bool {
        let allowed = [
            "/System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/Resources/WindowServer": "com.apple.WindowServer",
            "/System/Library/CoreServices/SystemUIServer.app/Contents/MacOS/SystemUIServer": "com.apple.systemuiserver",
            "/System/Library/CoreServices/ControlCenter.app/Contents/MacOS/ControlCenter": "com.apple.controlcenter"
        ]
        guard let path = executable(pid), let identifier = allowed[path] else { return false }
        return verifiedAppleOwner(pid, path: path, identifier: identifier)
    }

    private static func executable(_ pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        let path = String(decoding: buffer.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
        return URL(fileURLWithPath: path).resolvingSymlinksInPath().path
    }

    private static func verifiedAppleOwner(_ pid: pid_t, path: String, identifier: String) -> Bool {
        guard executable(pid) == path else { return false }
        var code: SecCode?, requirement: SecRequirement?
        guard SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributePid as String: pid] as CFDictionary, [], &code) == errSecSuccess,
              let code, SecRequirementCreateWithString(("anchor apple and identifier \"" + identifier + "\"") as CFString,
                  [], &requirement) == errSecSuccess, let requirement,
              SecCodeCheckValidity(code, [], requirement) == errSecSuccess,
              executable(pid) == path else { return false }
        return true
    }

    private struct WindowIdentity: Equatable {
        let id: Int
        let pid: Int32
        let frame: CGRect
        let layer: Int
        let sharing: Int
        @MainActor init?(_ row: [String: Any]) {
            guard let id = (row[kCGWindowNumber as String] as? NSNumber)?.intValue, id > 0,
                  let pid = (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value, pid > 0,
                  let frame = ExperienceV23DesktopPrivacy.bounds(row), frame.width > 0, frame.height > 0,
                  let layer = (row[kCGWindowLayer as String] as? NSNumber)?.intValue,
                  let sharing = (row[kCGWindowSharingState as String] as? NSNumber)?.intValue,
                  (row[kCGWindowIsOnscreen as String] as? NSNumber)?.boolValue == true else { return nil }
            self.id = id; self.pid = pid; self.frame = frame; self.layer = layer; self.sharing = sharing
        }
        @MainActor func stillCurrent() -> Bool {
            let rows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, 0) as? [[String: Any]] ?? []
            return rows.contains { WindowIdentity($0) == self }
        }
    }

    /// This identifies a known system cover for a private button-sized crop.
    /// It makes no claim about that cover's pixels or its full-screen opacity.
    struct MenuScreenshotCover: Equatable {
        let number: Int
        let pid: Int32
        let birth: UInt64
        let frame: CGRect
        let layer, sharing: Int
        let alpha: Double
        var receipt: [String: Any] {
            ["windowID": number, "ownerPID": pid, "ownerBirthMicroseconds": birth,
             "quartzBounds": NSStringFromRect(frame), "layer": layer, "sharing": sharing,
             "windowServerAlpha": alpha, "exactAppleScreenshotOwnerVerified": true,
             "pixelContribution": "unverified; private measured-button crop must independently match the production glyph",
             "wholeOverlayZeroAlphaClaimed": false]
        }
    }

    static func menuScreenshotCover(_ row: [String: Any], display: CGRect) -> MenuScreenshotCover? {
        guard let window = WindowIdentity(row), window.frame == display,
              window.layer == NSWindow.Level.mainMenu.rawValue, [1, 2].contains(window.sharing),
              let alphaValue = row[kCGWindowAlpha as String] as? NSNumber,
              CFGetTypeID(alphaValue) != CFBooleanGetTypeID() else { return nil }
        let alpha = alphaValue.doubleValue
        guard alpha.isFinite, alpha > 0, alpha <= 1 else { return nil }
        func birth() -> UInt64? {
            var value = proc_bsdinfo()
            let size = Int32(MemoryLayout<proc_bsdinfo>.size)
            guard proc_pidinfo(window.pid, PROC_PIDTBSDINFO, 0, &value, size) == size,
                  value.pbi_pid == UInt32(window.pid), value.pbi_uid == getuid() else { return nil }
            return value.pbi_start_tvsec * 1_000_000 + value.pbi_start_tvusec
        }
        let path = "/System/Library/CoreServices/screencaptureui.app/Contents/MacOS/screencaptureui"
        guard let started = birth(), started > 0,
              verifiedAppleOwner(window.pid, path: path, identifier: "com.apple.screencaptureui"),
              birth() == started else { return nil }
        return .init(number: window.id, pid: window.pid, birth: started, frame: window.frame,
                     layer: window.layer, sharing: window.sharing, alpha: alpha)
    }

    /// A pixel qualification, not an owner-name exemption. Some live Screenshot
    /// windows retain display-sized bounds and CG alpha=1 while their original
    /// window surface contains no nonzero alpha samples. Never close an unknown
    /// user's screenshot session, and never use an old proof for a new capture.
    static func allowsVerifiedZeroContributionScreenshot(_ row: [String: Any]) throws -> Bool {
        guard let scope = activeScope, NSApp.isActive, NSApp.currentSystemPresentationOptions.contains(.hideDock),
              CGPreflightScreenCaptureAccess(), let window = WindowIdentity(row),
              window.layer == NSWindow.Level.mainMenu.rawValue, [1, 2].contains(window.sharing) else { return false }
        let path = "/System/Library/CoreServices/screencaptureui.app/Contents/MacOS/screencaptureui"
        let identifier = "com.apple.screencaptureui"
        guard verifiedAppleOwner(window.pid, path: path, identifier: identifier),
              let screen = NSScreen.screens.first(where: {
                  guard let id = $0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return false }
                  return CGDisplayBounds(id.uint32Value) == window.frame
              }), window.stillCurrent() else { return false }
        let expected = [Int((window.frame.width * screen.backingScaleFactor).rounded()),
                        Int((window.frame.height * screen.backingScaleFactor).rounded())]
        var proof = windowMetadata(row)
        proof.merge(["executable": path, "signingIdentifier": identifier, "liveAppleSignatureVerified": true,
                     "method": "Fresh native screencapture -x -o -t png -l; entire unscaled alpha plane",
                     "expectedPixels": expected, "checkedAtUnixSeconds": Date().timeIntervalSince1970,
                     "privatePNGPublished": false]) { _, new in new }
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("NearpanePrivacyProof-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: temporary) }
        do {
            try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            let file = temporary.appendingPathComponent("native-window.png")
            let process = Process(); process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            process.arguments = ["-x", "-o", "-t", "png", "-l", String(window.id), file.path]
            process.standardOutput = FileHandle.nullDevice; process.standardError = FileHandle.nullDevice
            try process.run(); process.waitUntilExit()
            proof["captureExitCode"] = process.terminationStatus
            guard process.terminationStatus == 0 else { throw obstruction(row) }
            let data = try Data(contentsOf: file), alpha = try measureAlpha(data)
            proof.merge(["sha256": digest(data), "pixels": [alpha.width, alpha.height],
                         "pixelCount": alpha.width * alpha.height, "nonzeroAlpha": alpha.nonzero,
                         "minimumAlpha": alpha.minimum, "maximumAlpha": alpha.maximum]) { _, new in new }
            let stable = window.stillCurrent() && verifiedAppleOwner(window.pid, path: path, identifier: identifier)
            proof["identityGeometrySharingStableAfterCapture"] = stable
            guard activeScope === scope, NSApp.isActive, NSApp.currentSystemPresentationOptions.contains(.hideDock),
                  CGPreflightScreenCaptureAccess(), stable, expected == [alpha.width, alpha.height],
                  alpha.nonzero == 0, alpha.minimum == 0, alpha.maximum == 0 else { throw obstruction(row) }
            proof["status"] = "PASS"; scope.record(proof)
            return true
        } catch {
            proof["status"] = "FAIL"; scope.record(proof)
            throw failure("Apple Screenshot surface did not pass fresh zero-contribution verification; capture refused", detail: proof)
        }
    }

    private struct AlphaMeasurement {
        let width: Int, height: Int, nonzero: Int, minimum: Int, maximum: Int
    }
    private static func measureAlpha(_ data: Data) throws -> AlphaMeasurement {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil), image.width > 0, image.height > 0,
              image.width <= 16_384, image.height <= 16_384, image.width * image.height <= 67_108_864,
              image.bitsPerComponent <= 8 else {
            throw failure("Native alpha image is unreadable or cannot be checked without alpha quantization", detail: [:])
        }
        // Opaque initial bytes and copy blending prevent an unsuccessful draw
        // from looking like a transparent image. No resizing or sampling occurs.
        var bytes = [UInt8](repeating: 255, count: image.width * image.height * 4)
        let decoded = bytes.withUnsafeMutableBytes { memory -> Bool in
            guard let context = CGContext(data: memory.baseAddress, width: image.width, height: image.height,
                bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.setBlendMode(.copy); context.interpolationQuality = .none
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return true
        }
        guard decoded else { throw failure("Native alpha decode failed", detail: [:]) }
        var nonzero = 0, minimum = 255, maximum = 0
        for index in stride(from: 3, to: bytes.count, by: 4) {
            let alpha = Int(bytes[index]); if alpha != 0 { nonzero += 1 }
            minimum = min(minimum, alpha); maximum = max(maximum, alpha)
        }
        return .init(width: image.width, height: image.height, nonzero: nonzero, minimum: minimum, maximum: maximum)
    }
    private static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func obstruction(_ row: [String: Any]) -> NSError {
        failure("Unapproved visible surface overlaps the protected capture; no screenshot was requested", detail: windowMetadata(row))
    }

    static func failureMetadata(_ error: Error) -> [String: Any]? {
        let failure = error as NSError
        return failure.domain == errorDomain ? failure.userInfo["windowServerEvidence"] as? [String: Any] : nil
    }

    private static func failure(_ reason: String, detail: [String: Any]) -> NSError {
        NSError(domain: errorDomain, code: 1, userInfo: [NSLocalizedDescriptionKey: reason, "windowServerEvidence": detail])
    }

    private static func bounds(_ row: [String: Any]) -> CGRect? {
        guard let values = row[kCGWindowBounds as String] as? [String: Any] else { return nil }
        var frame = CGRect.zero
        guard CGRectMakeWithDictionaryRepresentation(values as CFDictionary, &frame),
              frame.minX.isFinite, frame.minY.isFinite, frame.width.isFinite, frame.height.isFinite else { return nil }
        return frame
    }

    private static func windowMetadata(_ row: [String: Any]) -> [String: Any] {
        let alpha = (row[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 0
        let pid = (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value ?? 0
        var result: [String: Any] = ["windowID": (row[kCGWindowNumber as String] as? NSNumber)?.uint32Value ?? 0,
            "ownerPID": pid,
            "layer": (row[kCGWindowLayer as String] as? NSNumber)?.intValue ?? -1,
            "sharingState": (row[kCGWindowSharingState as String] as? NSNumber)?.intValue ?? -1,
            "alpha": alpha.isFinite ? alpha : 0,
            "quartzBounds": bounds(row).map(NSStringFromRect) ?? "unavailable",
            "titlesRetained": false]
        result.merge(liveOwnerMetadata(pid)) { _, new in new }
        return result
    }

    /// Read identity from the kernel and the live guest, never CG owner titles.
    /// Diagnostics confer no admission: callers still apply exact path/ID rules.
    private static func liveOwnerMetadata(_ pid: pid_t) -> [String: Any] {
        let path = executable(pid)
        var result: [String: Any] = ["kernelExecutablePath": path as Any? ?? NSNull(), "liveAppleSignatureValid": false]
        var live: SecCode?, image: SecStaticCode?, fields: CFDictionary?, requirement: SecRequirement?
        let status = SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributePid as String: pid] as CFDictionary, [], &live)
        result["liveCodeLookupStatus"] = status
        guard status == errSecSuccess, let live else { return result }
        if SecCodeCopyStaticCode(live, [], &image) == errSecSuccess, let image,
           SecCodeCopySigningInformation(image, .init(rawValue: kSecCSSigningInformation), &fields) == errSecSuccess,
           let values = fields as? [String: Any] {
            result["liveSigningIdentifier"] = values[kSecCodeInfoIdentifier as String] as? String
        }
        let stable = path != nil && executable(pid) == path
        result["kernelExecutablePathStable"] = stable
        if SecRequirementCreateWithString("anchor apple" as CFString, [], &requirement) == errSecSuccess, let requirement {
            result["liveAppleSignatureValid"] = stable && SecCodeCheckValidity(live, [], requirement) == errSecSuccess
        }
        return result
    }
}
#endif
