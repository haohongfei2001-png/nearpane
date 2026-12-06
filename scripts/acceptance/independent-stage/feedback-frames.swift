// Opt-in companion to the isolated Release AXPress run. Only dash coordinates
// and original presentation times leave this process. No pixels or text are saved.
import AppKit
import CoreMedia
#if FEEDBACK_PATTERN_TEST && R4_SIGNED_OBSERVER
import CryptoKit
#endif
import ScreenCaptureKit

typealias Row = [String: Any]

private func row(_ url: URL) -> Row? {
    guard let bytes = try? Data(contentsOf: url), bytes.count < 262_144 else { return nil }
    return (try? JSONSerialization.jsonObject(with: bytes)) as? Row
}
private func emit(_ value: Row) {
    if let bytes = try? JSONSerialization.data(withJSONObject: value) {
        FileHandle.standardOutput.write(bytes + Data([10]))
    }
}
private func birth(_ pid: pid_t) -> UInt64? {
    var info = proc_bsdinfo()
    let size = Int32(MemoryLayout.size(ofValue: info))
    guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size,
          info.pbi_uid == getuid() else { return nil }
    return info.pbi_start_tvsec * 1_000_000 + info.pbi_start_tvusec
}
private func numbers(_ r: CGRect) -> [CGFloat] { [r.minX, r.minY, r.width, r.height] }

// Only fixed operating-system path classes are exported. Classification is for
// explaining a rejected strip and never makes an occluded frame admissible.
private func blockerClass(_ owner: pid_t?, panelPID: pid_t) -> String {
    guard let owner else { return "unknown" }
    if owner == panelPID { return "sameHost" }
    var path = [CChar](repeating: 0, count: 4096)
    guard proc_pidpath(owner, &path, UInt32(path.count)) > 0 else { return "external" }
    switch String(cString: path) {
    case "/System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/Resources/WindowServer": return "WindowServer"
    case "/System/Library/CoreServices/WindowManager.app/Contents/MacOS/WindowManager": return "WindowManager"
    case "/System/Library/CoreServices/Dock.app/Contents/MacOS/Dock": return "Dock"
    case "/System/Library/CoreServices/ControlCenter.app/Contents/MacOS/ControlCenter": return "ControlCenter"
    default: return "external"
    }
}

private struct DockCover: Equatable {
    let pid: pid_t, birth: UInt64, number: CGWindowID
    let bounds: CGRect
}

private struct Panel {
    let pid: pid_t, generation: UInt64, number: CGWindowID
    func matchesGroupRequest(_ request: Row, nonce: String, wholeCardOnly: Bool = false) -> Bool {
        guard request["nonce"] as? String == nonce, let host = request["host"] as? Row,
              host["pid"] as? pid_t == pid, host["birth"] as? UInt64 == generation,
              host["number"] as? CGWindowID == number, let ids = request["identifiers"] as? [String]
        else { return false }
        func groupIdentifier(_ id: String) -> Bool {
            guard let colon = id.firstIndex(of: ":"), UUID(uuidString: String(id[id.index(after: colon)...])) != nil
            else { return false }
            return ["native-held-group", "stage-group-select"].contains(String(id[..<colon]))
        }
        return !ids.isEmpty && (wholeCardOnly ? ids.allSatisfy(groupIdentifier) : ids.contains(where: groupIdentifier))
    }

    // WindowServer order is front to back. A covering window or unreadable
    // geometry leaves the frame unavailable, including when it is our own app.
    func unobscured(_ strip: CGRect?, panelScope: CGRect? = nil, displayScope: CGRect? = nil,
                    comparing cover: DockCover? = nil, candidateCover: ((DockCover) -> Void)? = nil, rejected: ((String) -> Void)? = nil) -> CGRect? {
        func reject(_ reason: String) -> CGRect? { rejected?(reason); return nil }
        guard birth(pid) == generation,
              let rows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, 0) as? [Row]
        else { return reject("ownerOrInventoryUnavailable") }
        for info in rows {
            let original = info[kCGWindowNumber as String] as? UInt32 == number
            let alpha = info[kCGWindowAlpha as String] as? Double
            if !original && alpha == 0 { continue }
            guard let dict = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: dict) else { return reject("geometryUnavailable") }
            if original {
                guard info[kCGWindowOwnerPID as String] as? pid_t == pid,
                      info[kCGWindowIsOnscreen as String] as? Bool == true, (alpha ?? 0) > 0,
                      strip.map({ bounds.contains($0) }) ?? true else { return reject("originalPanelChanged") }
                return bounds
            }
            if let strip, bounds.intersects(strip) {
                // A known covering Dock surface may be sampled using two display filters.
                // Its rectangle alone cannot tell whether a pending border was visible.
                if cover != nil || candidateCover != nil, let owner = info[kCGWindowOwnerPID as String] as? pid_t,
                   info[kCGWindowLayer as String] as? Int == 20, bounds.contains(strip),
                   blockerClass(owner, panelPID: pid) == "Dock", let born = birth(owner),
                   let id = info[kCGWindowNumber as String] as? CGWindowID {
                    let actual = DockCover(pid: owner, birth: born, number: id, bounds: bounds)
                    candidateCover?(actual)
                    if actual == cover { continue }
                }
                // Keep unrelated window and application identities out of the receipt.
                if let rejected {
                    let owner = blockerClass(info[kCGWindowOwnerPID as String] as? pid_t, panelPID: pid)
                    let layer = info[kCGWindowLayer as String] as? Int
                    let level = layer.map { "layer" + String($0) } ?? "unknownLayer"
                    let coverage: String
                    if let displayScope, bounds.contains(displayScope) { coverage = "coversDisplay" }
                    else if let panelScope, bounds.contains(panelScope) { coverage = "coversPanel" }
                    else if bounds.contains(strip) { coverage = "coversStrip" }
                    else { coverage = "partial" }
                    rejected(owner + "-" + level + "-" + coverage)
                }
                return nil
            }
        }
        return reject("originalPanelAbsent")
    }
}

// Ten complete periods. Test the two stroke polarities against the adjacent
// material. A solid selected / hover border and a single high-contrast glyph
// cannot meet the alternating three-on / three-off criterion across all periods.
func dashPolarity(_ pixel: (Int) -> Int) -> Int {
    var bands = [Int](repeating: 0, count: 6)
    for x in 0..<60 { bands[x % 6] += pixel(x) }
    for phase in 0..<6 {
        let sign = bands[(phase + 1) % 6] >= 0 ? 1 : -1
        if abs(bands[(phase + 1) % 6]) < 140 { continue }
        var matches = 0
        for k in 0..<9 {
            let start = phase + k * 6
            let a = pixel(start + 1) * sign, gap = abs(pixel(start + 4))
            if a >= 14 && gap <= 10 && a - gap >= 12 { matches += 1 }
        }
        if matches == 9 { return sign }
    }
    return 0
}

private final class Frames: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    let panel: Panel, strip: CGRect, nonce: String, factor: Double, offsetLow: Double, offsetHigh: Double
    let queue: DispatchQueue
    let cover: DockCover?
    let excludingPanel: Bool, captureID: UUID
    private var scopeRevision = 0
    private var callbacks = 0, stablePanelSamples = 0, completeFrames = 0, emittedFrames = 0
    var lastTicks: UInt64 = 0
    func reportCounts() {
        queue.sync {
            emit(["status":"CAPTURE_ENDED","callbacks":callbacks,"stablePanelSamples":stablePanelSamples,
                  "completeFrames":completeFrames,"emittedFrames":emittedFrames])
        }
    }
    private var priorBounds: CGRect?
    private var priorScopeUptime = Double.infinity
    private var firstCallback = true
    init?(panel: Panel, strip: CGRect, nonce: String, queue: DispatchQueue, cover: DockCover?, excludingPanel: Bool, captureID: UUID) {
        self.queue = queue; self.cover = cover; self.excludingPanel = excludingPanel; self.captureID = captureID
        let low = ProcessInfo.processInfo.systemUptime, ticks = mach_absolute_time()
        let high = ProcessInfo.processInfo.systemUptime
        var tb = mach_timebase_info_data_t()
        guard mach_timebase_info(&tb) == 0, tb.denom > 0, high-low < 0.001 else { return nil }
        factor = Double(tb.numer) / Double(tb.denom) / 1e9
        offsetLow = low - Double(ticks) * factor
        offsetHigh = high - Double(ticks) * factor
        self.panel = panel; self.strip = strip; self.nonce = nonce
    }
    // On a static scene the first complete buffer can be the only pre-click image.
    // Establish this sink's own earlier CG read immediately before starting its filter.
    func prime() {
        queue.sync {
            priorBounds = panel.unobscured(strip, comparing: cover)
            priorScopeUptime = ProcessInfo.processInfo.systemUptime
            if priorBounds != nil { scopeRevision += 1 }
        }
    }
    func stream(_ stream: SCStream, didStopWithError error: Error) {
        emit(["status":"UNAVAILABLE","reason":"captureStopped","code":(error as NSError).code])
    }
    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        callbacks += 1
        let before = priorBounds, readStart = priorScopeUptime, primed = firstCallback
        firstCallback = false
        priorBounds = panel.unobscured(strip, comparing: cover)
        priorScopeUptime = ProcessInfo.processInfo.systemUptime
        if before != priorBounds { scopeRevision += 1 }
        guard type == .screen, let frame = priorBounds, before == frame, sample.isValid else { return }
        stablePanelSamples += 1
        guard let meta = (CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[SCStreamFrameInfo:Any]])?.first,
              let status = meta[.status] as? Int, status == SCFrameStatus.complete.rawValue else { return }
        completeFrames += 1
        guard let ticks = meta[.displayTime] as? UInt64, ticks > lastTicks, sample.presentationTimeStamp.isNumeric,
              let image = sample.imageBuffer, CVPixelBufferGetWidth(image) == Int(strip.width),
              CVPixelBufferGetHeight(image) == Int(strip.height),
              CVPixelBufferGetPixelFormatType(image) == kCVPixelFormatType_32BGRA,
              CVPixelBufferLockBaseAddress(image, .readOnly) == kCVReturnSuccess else { return }
        defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
        let callback = ProcessInfo.processInfo.systemUptime, low = Double(ticks)*factor+offsetLow
        let high = Double(ticks)*factor+offsetHigh
        guard readStart <= low, (!primed || low-readStart < 0.15), low <= callback, callback-low < 0.15, let base = CVPixelBufferGetBaseAddress(image) else { return }
        lastTicks = ticks
        let bytes = base.assumingMemoryBound(to: UInt8.self), stride = CVPixelBufferGetBytesPerRow(image)
        var top = [Int](), bottom = [Int](), lightTop = [Int](), lightBottom = [Int]()
        func luminance(_ x: Int, _ y: Int) -> Int {
            let i = y*stride + 4*x
            return (Int(bytes[i])*29 + Int(bytes[i+1])*150 + Int(bytes[i+2])*77) >> 8
        }
        for y in 0..<Int(strip.height) {
            let global = Int(strip.minY) + y
            if y + 3 < Int(strip.height) {
                let sign = dashPolarity { luminance($0, y) - luminance($0, y+3) }
                if sign > 0 { lightTop.append(global) } else if sign < 0 { top.append(global) }
            }
            if y >= 3 {
                let sign = dashPolarity { luminance($0, y) - luminance($0, y-3) }
                if sign > 0 { lightBottom.append(global) } else if sign < 0 { bottom.append(global) }
            }
        }
        guard panel.unobscured(strip, comparing: cover) == frame else { scopeRevision += 1; priorBounds = nil; return }
        let hid = [CGEventType.leftMouseDown,.rightMouseDown,.otherMouseDown,.keyDown,.scrollWheel].map {
            CGEventSource.counterForEventType(.hidSystemState, eventType:$0)
        }
        emittedFrames += 1
        emit(["status":excludingPanel ? "FRAME_WITHOUT_TARGET_PANEL" : "FRAME",
              "captureID":captureID.uuidString,"scopeRevision":scopeRevision,
              "requiresPanelExclusion":cover != nil, "nonce":nonce,"pid":panel.pid,"birth":panel.generation,"number":panel.number,
              "panel":numbers(frame),"strip":numbers(strip),"top":top,"bottom":bottom,
              "lightTop":lightTop,"lightBottom":lightBottom,"hid":hid,
              "ticks":ticks,"pts":sample.presentationTimeStamp.seconds,
              "low":low,"high":high,"callback":callback])
    }
}

@main private struct Observer {
    static func main() async {
        #if FEEDBACK_PATTERN_TEST
        #if R4_SIGNED_OBSERVER
        let key = P256.Signing.PrivateKey(), data = Data("single signed fixture cohort".utf8)
        let signature = try! key.signature(for: data).derRepresentation, der = key.publicKey.derRepresentation
        precondition(NPVerifyR4GrantSignature(der, data, signature))
        precondition(!NPVerifyR4GrantSignature(der, data + Data([0]), signature))
        precondition(!NPVerifyR4GrantSignature(der.dropLast(), data, signature))
        precondition(!NPVerifyR4GrantSignature(P256.Signing.PrivateKey().publicKey.derRepresentation, data, signature))
        #endif
        for offset in 0..<6 {
            for sign in [-1, 1] {
                precondition(dashPolarity { (($0 + offset) % 6 < 3 ? 28 : 2) * sign } == sign)
            }
        }
        precondition(dashPolarity { _ in 0 } == 0 && dashPolarity { _ in 22 } == 0)
        precondition(dashPolarity { $0 % 10 < 5 ? 45 : 1 } == 0)
        precondition(dashPolarity { $0 < 25 && $0 % 6 < 3 ? 35 : 0 } == 0)
        let panel = Panel(pid: 111, generation: 222, number: 333)
        let original: Row = ["pid": pid_t(111), "birth": UInt64(222), "number": CGWindowID(333)]
        let group = "native-held-group:" + UUID().uuidString
        let req: Row = ["host": original, "nonce": "session", "identifiers": [group]]
        precondition(panel.matchesGroupRequest(req, nonce: "session"))
        let opening = req.merging(["identifiers": ["current-desktop-window:4:5", group]]) { $1 }
        precondition(panel.matchesGroupRequest(req, nonce: "session", wholeCardOnly: true))
        precondition(!panel.matchesGroupRequest(opening, nonce: "session", wholeCardOnly: true))
        precondition(!panel.matchesGroupRequest(req, nonce: "another"))
        precondition(!panel.matchesGroupRequest(req.merging(["host": original.merging(["birth": UInt64(223)]) { $1 }]) { $1 }, nonce: "session"))
        precondition(!panel.matchesGroupRequest(req.merging(["identifiers": ["native-space-window:1:2"]]) { $1 }, nonce: "session"))
        return
        #else
        guard CommandLine.arguments.count == 3, let pid = pid_t(CommandLine.arguments[1]), pid > 1 else { return }
        let output = URL(fileURLWithPath: CommandLine.arguments[2]).resolvingSymlinksInPath()
        guard let cfg = row(output.appendingPathComponent("config.json")), let nonce = cfg["nonce"] as? String,
              UUID(uuidString: nonce) != nil,
              let generation = birth(pid), CGPreflightScreenCaptureAccess() else {
            emit(["status":"UNAVAILABLE","reason":"sessionOrCapturePermissionUnavailable"]); return
        }
        var path = [CChar](repeating: 0, count: 4096)
        guard proc_pidpath(pid, &path, UInt32(path.count)) > 0 else {
            emit(["status":"UNAVAILABLE","reason":"originalExecutableUnconfirmed"]); return
        }
        let live = URL(fileURLWithPath:String(cString:path)).resolvingSymlinksInPath()
        let app = live.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        if Bundle(url:app)?.bundleIdentifier == "com.holdsnow.nearpane.alpha" {
            #if R4_SIGNED_OBSERVER
            let deadline = ContinuousClock.now.advanced(by: .seconds(180))
            let consumed = output.appendingPathComponent("r4-cohort-consumed.json")
            while birth(pid) == generation, !FileManager.default.fileExists(atPath: consumed.path), ContinuousClock.now < deadline {
                try? await Task.sleep(for: .milliseconds(100))
            }
            guard birth(pid) == generation, NPVerifiedR4Host(pid, generation, output.path, nonce) else {
                emit(["status":"UNAVAILABLE","reason":"originalSignedCohortUnconfirmed"]); return
            }
            #else
            emit(["status":"UNAVAILABLE","reason":"signedVerifierUnavailable"]); return
            #endif
        } else {
            let expected = output.appendingPathComponent("NearpaneIndependentStage.app")
            guard let bundle = Bundle(url: expected), bundle.bundleIdentifier == "com.holdsnow.nearpane.independent-stage-candidate",
                  bundle.object(forInfoDictionaryKey:"NearpaneIndependentStageAcceptance") as? Int == 1,
                  bundle.object(forInfoDictionaryKey:"NearpaneIndependentStageWorkspace") == nil,
                  live == bundle.executableURL?.resolvingSymlinksInPath() else {
                emit(["status":"UNAVAILABLE","reason":"originalAcceptanceBundleUnconfirmed"]); return
            }
        }
        // This optional read-only trace is outside frame callbacks. The Controller's
        // original independent inventory comparison still decides cleanup.
        func inventory(_ phase: String, _ streamID: UUID? = nil) {
            #if R4_FEEDBACK_SPACE_DIAGNOSTICS
            let began = ProcessInfo.processInfo.systemUptime
            let connection = NPReadOnlySpacesOpen()
            let ids = connection == 1 ? NPReadAllSpaceNumbers() as? [UInt64] : nil
            emit(["status":"CAPTURE_SPACE_INVENTORY", "phase":phase, "nonce":nonce,
                  "hostPID":pid, "hostBirth":generation, "observerPID":getpid(),
                  "captureID":streamID?.uuidString as Any? ?? NSNull(), "connection":connection,
                  "spaceNumbers":ids as Any? ?? NSNull(), "beganUptime":began,
                  "endedUptime":ProcessInfo.processInfo.systemUptime])
            #endif
        }
        inventory("observerAdmitted")
        defer { inventory("observerReturning") }
        emit(["status":"AWAITING_ENROLLED_PANEL"])
        var enrollment: Panel?
        while birth(pid) == generation && enrollment == nil && !Task.isCancelled {
            let files = (try? FileManager.default.contentsOfDirectory(at: output, includingPropertiesForKeys:nil)) ?? []
            for file in files where file.lastPathComponent.hasPrefix("r4-press-") && file.lastPathComponent.hasSuffix(".request.json") {
                guard let request = row(file), request["nonce"] as? String == nonce,
                      let host = request["host"] as? Row, host["pid"] as? pid_t == pid,
                      host["birth"] as? UInt64 == generation, let number = host["number"] as? UInt32, number > 0 else { continue }
                let panel = Panel(pid:pid,generation:generation,number:number)
                // The opening singleton precedes the merge and removal of a card. Its panel
                // can disappear during relayout before any measured mixed selection starts.
                if cfg["productScenario"] as? String == "mixedSelection",
                   !panel.matchesGroupRequest(request, nonce: nonce, wholeCardOnly: true) { continue }
                enrollment = panel
                break
            }
            if enrollment == nil { try? await Task.sleep(for:.milliseconds(40)) }
        }
        do {
            guard let panel = enrollment else {
                emit(["status":"UNAVAILABLE","reason":"hostEndedBeforePanelEnrollment"]); return
            }
            guard let bounds = panel.unobscured(nil), bounds.width >= 96 else {
                emit(["status":"UNAVAILABLE","reason":"enrolledPanelBoundsUnavailable"]); return
            }
            inventory("beforeShareableContent")
            let available = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly:true)
            inventory("afterShareableContent")
            // Bind the actual panel to one physical display. Other displays do
            // not affect this fixed crop; a spanning or ambiguous panel does.
            let panelDisplays = available.displays.filter { $0.frame.contains(bounds) }
            guard panelDisplays.count == 1, let display = panelDisplays.first,
                  let targetWindow = available.windows.first(where: { $0.windowID == panel.number && $0.owningApplication?.processID == pid }),
                  display.frame.contains(bounds) else {
                emit(["status":"UNAVAILABLE","reason":"enrolledPanelDisplayNotInCaptureInventory",
                      "displayCount":available.displays.count,"matchingDisplayCount":panelDisplays.count]); return
            }
            // Select one fixed crop before capture. The enrolled panel may still be
            // changing height or temporarily covered during the first AX input.
            // Only the actual AX rectangle and clean, composited frames qualify a card.
            let clock = ProcessInfo.processInfo
            let started = clock.systemUptime
            var windowDeadline = started + 2
            var seenRequests = Set<URL>(), laterInputs = 0
            func newGroupInput() -> Bool {
                var found = false
                let files = (try? FileManager.default.contentsOfDirectory(at: output, includingPropertiesForKeys: nil)) ?? []
                for file in files where file.lastPathComponent.hasPrefix("r4-press-") && file.lastPathComponent.hasSuffix(".request.json") {
                    guard !seenRequests.contains(file), let request = row(file) else { continue }
                    seenRequests.insert(file)
                    if panel.matchesGroupRequest(request, nonce: nonce) { found = true }
                }
                return found
            }
            var selected: CGRect?
            var selectedCover: DockCover?
            var attempts = 0, small = 0, obscured = 0, missing = 0
            var blockers: [String: Int] = [:]
            repeat {
                attempts += 1
                var comparison: (CGRect, DockCover)?
                if let live = panel.unobscured(nil), live.width >= 96, display.frame.contains(live) {
                    let card = ceil(16 + (live.width - 16) * display.frame.height / display.frame.width)
                    let top = ceil(live.minY), bottom = floor(live.maxY)
                    let spans = [(top, min(bottom, top + 2 * card + 8)),
                                 (top, min(bottom, top + card)),
                                 (top + card + 8, min(bottom, top + 2 * card + 8))]
                    let positions = [floor(live.midX) - 30, ceil(live.minX) + 12, floor(live.maxX) - 72]
                    var allCovered = false
                    for x in positions {
                        for (start, end) in spans {
                            guard end - start >= 64, end - start <= 1024 else { small += 1; continue }
                            let candidate = CGRect(x: x, y: start, width: 60, height: end - start)
                            var dock: DockCover?
                            let checked = panel.unobscured(candidate, panelScope: live, displayScope: display.frame,
                                                          candidateCover: { dock = $0 }) { reason in
                                blockers[reason, default: 0] += 1
                                allCovered = reason.hasSuffix("-coversPanel") || reason.hasSuffix("-coversDisplay")
                            }
                            guard checked == live else {
                                if comparison == nil, let dock, panel.unobscured(candidate, comparing: dock) == live {
                                    comparison = (candidate, dock)
                                }
                                if checked != nil { blockers["originalPanelMoved", default: 0] += 1 }
                                obscured += 1
                                if allCovered { break }
                                continue
                            }
                            selected = candidate
                            break
                        }
                        if allCovered || selected != nil { break }
                    }
                } else { missing += 1 }
                if selected == nil, let comparison {
                    selected = comparison.0; selectedCover = comparison.1
                }
                if selected != nil { break }
                if clock.systemUptime >= windowDeadline {
                    // A transient opening overlay must not discard later genuine inputs.
                    // Between inputs monitor only the observer's own request directory.
                    _ = newGroupInput()
                    while !Task.isCancelled && birth(pid) == generation && clock.systemUptime < started + 45 && laterInputs < 3 {
                        try await Task.sleep(for: .milliseconds(120))
                        if newGroupInput() {
                            laterInputs += 1
                            windowDeadline = clock.systemUptime + 0.3
                            break
                        }
                    }
                    if clock.systemUptime >= windowDeadline { break }
                }
                try await Task.sleep(for: .milliseconds(50))
            } while !Task.isCancelled && birth(pid) == generation
            guard let strip = selected else {
                emit(["status":"UNAVAILABLE","reason":"enrolledPanelHasNoVerifiedCaptureStrip","attempts":attempts,
                      "laterGroupInputWindows":laterInputs,"outsideHeightLimits":small,"coveredOrGeometryChanged":obscured,"missingPanelBounds":missing,"blockers":blockers])
                return
            }
            func capture(_ selectedCover: DockCover?, id captureID: UUID) async throws -> Bool {
                defer { inventory("captureReturning", captureID) }
                let queue = DispatchQueue(label: "nearpane.acceptance.presented-frames")
                guard let sink = Frames(panel:panel,strip:strip,nonce:nonce,queue:queue,cover:selectedCover,excludingPanel:false,captureID:captureID) else {
                    emit(["status":"UNAVAILABLE","reason":"presentationClockCalibrationFailed"]); return false
                }
                let config = SCStreamConfiguration()
                config.sourceRect = strip.offsetBy(dx:-display.frame.minX, dy:-display.frame.minY)
                config.width = Int(strip.width); config.height = Int(strip.height)
                config.pixelFormat = kCVPixelFormatType_32BGRA; config.showsCursor = false
                config.minimumFrameInterval = CMTime(value:1,timescale:30); config.queueDepth = 3
                inventory("beforeStreamConstruction", captureID)
                let stream = SCStream(filter:SCContentFilter(display:display,excludingWindows:[]),configuration:config,delegate:sink)
                try stream.addStreamOutput(sink,type:.screen,sampleHandlerQueue:sink.queue)
                var exclusion: SCStream?
                var exclusionSink: Frames?
                if selectedCover != nil {
                    guard let without = Frames(panel:panel,strip:strip,nonce:nonce,queue:queue,cover:selectedCover,excludingPanel:true,captureID:captureID)
                    else { emit(["status":"UNAVAILABLE","reason":"panelExclusionClockUnavailable"]); return false }
                    let other = SCStream(filter:SCContentFilter(display:display,excludingWindows:[targetWindow]),
                                         configuration:config,delegate:without)
                    try other.addStreamOutput(without,type:.screen,sampleHandlerQueue:queue)
                    inventory("beforeExclusionStart", captureID)
                    without.prime()
                    try await other.startCapture()
                    inventory("afterExclusionStart", captureID)
                    exclusion = other; exclusionSink = without
                }
                inventory("beforeDisplayStart", captureID)
                sink.prime()
                do { try await stream.startCapture() }
                catch { try? await exclusion?.stopCapture(); throw error }
                inventory("afterDisplayStart", captureID)
                emit(["status":"CAPTURE_STARTED","panel":panel.number,"laterGroupInputWindows":laterInputs,"openingBlockers":blockers,"captureID":captureID.uuidString,"strip":numbers(strip)])
                while birth(pid) == generation && !Task.isCancelled {
                    if panel.unobscured(strip, comparing: selectedCover) == nil {
                        emit(["status":"CAPTURE_STOPPING","reason":"panelNoLongerProvenUnobscured","captureID":captureID.uuidString]); break
                    }
                    try await Task.sleep(for:.milliseconds(100))
                }
                inventory("beforeDisplayStop", captureID)
                try await stream.stopCapture()
                inventory("afterDisplayStop", captureID)
                if let exclusion {
                    try await exclusion.stopCapture()
                    inventory("afterExclusionStop", captureID)
                }
                exclusionSink?.reportCounts()
                sink.reportCounts()
                return !Task.isCancelled && birth(pid) == generation
            }
            // When the original panel is temporarily withdrawn, stop both filters. Start a
            // new pair only after two fresh reads prove this exact panel and crop again.
            // A new capture ID prevents joining a pre-interruption baseline to the new stream.
            for attempt in 0..<5 {
                guard try await capture(selectedCover, id: UUID()), attempt < 4 else { break }
                let deadline = clock.systemUptime + 4
                var previous: CGRect?, previousCover: DockCover?, admitted = false
                while !Task.isCancelled && birth(pid) == generation && clock.systemUptime < deadline {
                    try await Task.sleep(for: .milliseconds(75))
                    var candidate: DockCover?
                    let clear = panel.unobscured(strip, candidateCover: { candidate = $0 })
                    let proposed = clear == nil ? candidate : nil
                    let observed = clear ?? proposed.flatMap { panel.unobscured(strip, comparing: $0) }
                    if let observed, display.frame.contains(observed), previous == observed, proposed == previousCover {
                        selectedCover = proposed; admitted = true; break
                    }
                    previous = observed; previousCover = proposed
                }
                if !admitted { break }
            }
        } catch { emit(["status":"UNAVAILABLE","reason":"observerFailed","code":(error as NSError).code]) }
        #endif
    }
}
