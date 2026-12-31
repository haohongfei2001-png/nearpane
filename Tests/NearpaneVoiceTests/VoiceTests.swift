import Testing
import Foundation
import AppKit
import SwiftUI
import NearpaneCore
import SaytileVoiceUI
@testable import SaytileKit
@testable import NearpaneVoice

@MainActor
final class ScriptedInput: VoiceInput {
    let update: (CaptureState, Float, String?) -> Void
    var retried: UUID?
    var archiveRetryRunning = false
    var isArchiveRetryInProgress: Bool { archiveRetryRunning }
    var closed = false
    var onShutdown: (() -> Void)?
    var permissionDenied = false
    var pendingStart: (() async throws -> Void)?
    private(set) var captureIntent: UUID?
    func setCaptureIntent(_ id: UUID?) { captureIntent = id }
    var resumeRequested = false
    private(set) var permissionRequests: [Bool] = []
    init(_ update: @escaping (CaptureState, Float, String?) -> Void) { self.update = update }
    func start(requestPermission: Bool) async throws {
        permissionRequests.append(requestPermission)
        if permissionDenied { throw CocoaError(.fileReadNoPermission) }
        resumeRequested = true
        if let pendingStart { try await pendingStart(); return }
        update(.listening, 0, nil)
    }
    func pause() async { resumeRequested = false; update(.paused, 0, nil) }
    func retry(_ id: UUID) async { retried = id }
    var played: [UUID] = []
    var playbackID: UUID?
    var playbackEnded: (() -> Void)?
    var playbackNotice: ((String?) -> Void)?
    func playArchive(_ members: [UUID], id: UUID, notice: @escaping (String?) -> Void,
                     ended: @escaping () -> Void) async throws {
        played = members; playbackID = id; playbackEnded = ended; playbackNotice = notice
    }
    func stopArchivePlayback() { playbackID = nil; playbackEnded = nil; playbackNotice = nil }
    var configurations: [Bool] = []
    var revocations = 0
    func revokeCloud() { revocations += 1 }
    func configure(_ configuration: RecognitionConfiguration) async { configurations.append(configuration.cloudEnabled) }
    func shutdown() async { closed = true; onShutdown?() }
}

@MainActor @Suite(.serialized)
struct VoiceTests {
    @Test func localReadinessDistinguishesUncheckedFromMissingWithoutDownloading() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let name = "nearpane.tests." + UUID().uuidString
        let prefs = try #require(UserDefaults(suiteName: name))
        defer {
            prefs.removePersistentDomain(forName: name)
            try? FileManager.default.removeItem(at: root)
        }
        let models = VoiceLocalModels(root: root.appending(path: "Models"), previous: nil,
                                      helpers: root.appending(path: "Helpers"), preference: prefs)
        #expect(!models.checked && !models.needsSetup)
        let resolved = await models.resolve(inventory: true)
        #expect(models.checked)
        #expect(models.needsSetup == (resolved == nil))
        #expect(models.current == resolved?.0)
        #expect(models.available.isSubset(of: [.apple]))
        #expect(!models.preparing && models.requested == nil)
        #expect(!FileManager.default.fileExists(atPath: root.appending(path: "Helpers").path))
    }

    @Test func aMissingPackagedEngineNeverStartsTheModelDownload() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let name = "nearpane.tests." + UUID().uuidString
        let prefs = try #require(UserDefaults(suiteName: name))
        defer {
            prefs.removePersistentDomain(forName: name)
            try? FileManager.default.removeItem(at: root)
        }
        var downloads = [LocalASRID]()
        let helperDirectory = root.appending(path: "Helpers")
        let models = VoiceLocalModels(root: root.appending(path: "Models"), previous: nil,
            helpers: helperDirectory, preference: prefs,
            requestDownload: { _, id in downloads.append(id) })
        await models.prepare(.qwen)
        #expect(downloads.isEmpty)
        #expect(models.failure?.contains("缺少本机识别组件") == true)
        #expect(!models.preparing && models.current != .qwen)

        // A present executable alone cannot run Qwen without its bundled shader.
        try FileManager.default.createDirectory(at: helperDirectory, withIntermediateDirectories: true)
        let helper = helperDirectory.appending(path: "SaytileModelWorker")
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: helper)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: helper.path)
        await models.prepare(.qwen)
        #expect(downloads.isEmpty)
        #expect(models.failure?.contains("缺少本机识别组件") == true)
        #expect(!models.preparing && models.current != .qwen)

        // Explicit preparation is still admitted when both packaged resources
        // exist. The injected downloader proves the branch without networking.
        let resources = root.appending(path: "Resources")
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        try Data([1]).write(to: resources.appending(path: "default.metallib"))
        await models.prepare(.qwen)
        #expect(downloads == [.qwen])
        #expect(models.failure != nil && !models.preparing)
        #expect(models.current != .qwen && !models.available.contains(.qwen))
    }

    @Test func captureTargetKeepsSaytileFootprintWhileLegacyGeometryIsRetired() {
        var settings = DisplaySettings()
        func size(_ width: Double) -> CGSize {
            VoiceSurface.captureButtonSize(in: .init(width: width, height: 100), settings: settings)
        }
        #expect(size(240) == CGSize(width: 54, height: 26))
        #expect(size(220) == CGSize(width: 54, height: 26))
        #expect(size(420) == CGSize(width: 54, height: 26))
        settings.measures[.voiceButtonWidth] = .init(39)
        settings.measures[.voiceButtonHeight] = .init(31)
        #expect(size(240) == CGSize(width: 54, height: 26))
        settings.measures[.voiceButtonWidth] = .init(22.5, .percent)
        #expect(size(240) == CGSize(width: 54, height: 26))
        #expect(VoiceSurface.captureButtonSize(in: .init(width: 240, height: 44), settings: settings)
                == VoiceSurface.captureButtonSize(in: .init(width: 240, height: 192), settings: settings))
    }

    @Test func footerMatchesSharedSaytileLayoutAtEverySupportedSize() {
        for size in [CGSize(width: 240, height: 124), CGSize(width: 240, height: 144), CGSize(width: 414, height: 298)] {
            let layout = VoicePanelLayout(size: size, inRail: false)
            #expect(VoiceControlMetrics.copySize == layout.copyFrame.size)
            #expect(VoiceControlMetrics.captureSize == layout.captureFrame.size)
            #expect(VoiceControlMetrics.leading == layout.copyFrame.minX)
            #expect(abs(size.width - layout.captureFrame.maxX - VoiceControlMetrics.trailing) < 0.01)
            #expect(VoiceControlMetrics.bottom == layout.captureFrame.minY)
            #expect(abs(layout.transcriptFrame.minX + 2 - VoiceControlMetrics.transcriptLeading) < 0.01)
            #expect(abs(size.width - layout.transcriptFrame.maxX + 2 - VoiceControlMetrics.transcriptTrailing) < 0.01)
        }
    }

    @Test func editingRetainsTheSameBoardWithoutStartingCapture() async throws {
        let dir = directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let module = VoiceModule(directory: dir)
        #expect(module.panelIsCompact)
        let editor = UUID(), otherSurface = UUID()
        module.setBoardEditing(true, surface: editor)
        module.setBoardEditing(false, surface: otherSurface)
        #expect(module.sidebarMinimumHeight == 124 && !module.panelIsCompact)
        #expect(module.capture == .paused && !module.active)
        module.setBoardEditing(false, surface: editor)
        #expect(module.panelIsCompact && module.capture == .paused)
        #expect(module.latestPreview.isEmpty)
        #expect(module.sidebarMinimumHeight == 124)
    }

    func directory() -> URL {
        URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent(ProcessInfo.processInfo.environment["NEARPANE_TEST_DIRECTORY"] ?? ".build/test-data").appendingPathComponent("voice-" + UUID().uuidString)
    }

    @Test func compactVoiceUsesTheExistingDeviceWithoutRequestingPermission() async throws {
        let dir = directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        var devices: [ScriptedInput] = []
        let module = VoiceModule(openStore: { try SaytileStore(directory: dir) }, makeInput: { _, update in
            let device = ScriptedInput(update)
            devices.append(device)
            return device
        })
        try module.start()
        await module.waitForTransition()
        await module.toggle(requestPermission: false)
        let device = try #require(devices.first)
        #expect(device.permissionRequests == [false] && module.capture == .listening)
        device.update(.speaking, 0.6, nil)
        #expect(module.control.state == .recognizing)
        await module.toggle(requestPermission: false)
        #expect(module.capture == .paused && !device.closed)
        await module.toggle()
        #expect(devices.count == 1 && device.permissionRequests == [false, true])
        module.stop()
        await module.waitForTransition()
    }

    @Test func residentHostBoundariesPauseOnceAndRequireAnExplicitRestart() async throws {
        let dir = directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        var input: ScriptedInput?
        let module = VoiceModule(openStore: { try SaytileStore(directory: dir) },
            makeInput: { _, changed in
                let device = ScriptedInput(changed)
                input = device
                return device
            })
        try module.start()
        await module.waitForTransition()
        #expect(module.interruptForHost(.session) == nil)
        for boundary in [VoiceHostInterruption.fullscreen, .session] {
            await module.toggle(requestPermission: false)
            let device = try #require(input)
            device.update(.speaking, 0.5, nil)
            let interrupted = try #require(module.interruptForHost(boundary))
            #expect(module.interruptForHost(boundary) == nil)
            await interrupted.value
            #expect(module.capture == .interrupted(boundary.message))
            #expect(module.control.state == .paused)
            #expect(!device.closed)
        }
        #expect(input?.permissionRequests == [false, false])
        module.stop()
        await module.waitForTransition()
    }

    @Test func captureButtonFollowsDomainIncludingSilenceAndLateEvents() async throws {
        let dir = directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        var input: ScriptedInput?
        let module = VoiceModule(openStore: { try SaytileStore(directory: dir) },
                                 makeInput: { _, update in let device = ScriptedInput(update); input = device; return device })
        try module.start()
        await module.waitForTransition()
        #expect(input == nil)
        #expect(module.control.state == .paused)
        #expect(!module.updateRequiresVoiceToFinish)
        await module.toggle()
        let device = try #require(input)
        #expect(module.control.state == .standby)
        #expect(module.updateRequiresVoiceToFinish)
        device.update(.speaking, 0.2, nil)
        let quiet = try #require(module.control.liveVoiceLevel)
        device.update(.speaking, 0.9, nil)
        #expect(module.control.state == .recognizing)
        #expect(module.updateRequiresVoiceToFinish)
        #expect(try #require(module.control.liveVoiceLevel) > quiet)
        device.update(.listening, 0.2, nil)
        #expect(module.control.state == .standby && module.control.liveVoiceLevel == nil)
        await module.toggle()
        #expect(module.control.state == .paused)
        module.stop()
        try module.start()
        await module.waitForTransition()
        device.update(.speaking, 1, nil)
        #expect(device.closed && module.control.state == .paused)
        module.stop(); await module.waitForTransition()
    }

    @Test func realStoreProjectsOneCorrectedStreamProtectsEditsAndRestoresAfterShutdown() async throws {
        let dir = directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try SaytileStore(directory: dir)
        let module = VoiceModule(openStore: { store }, makeInput: { _, update in ScriptedInput(update) })
        try module.start()
        await module.waitForTransition()
        let first = try await store.createRecording(createdAt: Date(timeIntervalSince1970: 10))
        let ticket = try await store.beginRecognition(recordingID: first.id)
        _ = try await store.applyRecognition(ticket: ticket, text: "合成测试 甲", isFinal: false)
        await module.refresh()
        #expect(module.transcript == "合成测试 甲")
        _ = try await store.applyRecognition(ticket: ticket, text: "合成测试，甲。", isFinal: true)
        await module.refresh()
        #expect(module.transcript == "合成测试，甲。")
        #expect(await module.saveEdit(first.id, text: "原话🪴"))
        _ = try await store.applyRecognition(ticket: ticket, text: "稍后修订", isFinal: true)
        let second = try await store.createRecording(createdAt: Date(timeIntervalSince1970: 20))
        let next = try await store.beginRecognition(recordingID: second.id)
        _ = try await store.applyRecognition(ticket: next, text: "第二段", isFinal: false)
        try await store.failRecognition(ticket: next, message: "synthetic interruption")
        await module.refresh()
        let expected = "原话🪴\n第二段"
        #expect(module.transcript == expected)
        #expect(module.rows.last?.recognitionState == .failed)
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let token = module.beginVoiceCopyIntent(pasteboard)
        #expect(token.intent.finish(text: module.transcript, to: pasteboard) == .copied)
        #expect(pasteboard.string(forType: .string) == expected)
        #expect(try !module.snapshot().message.contains("原话"))
        module.stop(); await module.waitForTransition()
        let restored = VoiceModule(directory: dir)
        try restored.start(); await restored.waitForTransition()
        #expect(restored.transcript == expected)
        #expect(restored.control.state == .paused)
        restored.stop(); await restored.waitForTransition()
    }

    @Test func originalLocalIngressPublishesARevisionToTheIdleHostWithoutPollingOrAudio() async throws {
        let dir = directory(); defer { try? FileManager.default.removeItem(at: dir) }
        let store = try SaytileStore(directory: dir)
        let module = VoiceModule(openStore: { store }, makeInput: { _, callback in
            Issue.record("A domain revision should not open the microphone.")
            return ScriptedInput(callback)
        })
        try module.start(); await module.waitForTransition()
        let row = try await store.createRecording()
        let ticket = try await store.beginRecognition(recordingID: row.id)
        let ingress = LocalCandidateIngress(store: store, ticket: ticket)
        let text = "这段原话。"
        try await ingress.receive(.init(text: text, stableUTF16Length: text.utf16.count, audioEndSeconds: 1.2,
                                       language: "zh", isComplete: true))
        try await ingress.finish()
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while module.transcript != text && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        #expect(module.transcript == text && module.rows.count == 1 && module.control.state == .paused)
        module.stop(); await module.waitForTransition()
    }

    @Test func offlineConfigurationRetainsOneLanguageExpertAndOneTextCore() throws {
        for language in [LanguagePreference.chinese, .english, .chineseEnglishMixed] {
            var config = RecognitionConfiguration()
            config.languagePreference = language
            #expect(!config.cloudEnabled)
            #expect(config.activeModels.filter { $0.purpose.isStreaming }.count == 1)
            #expect(config.activeModels.filter { $0.purpose == .textFusion }.map(\.model) == ["gpt-6-astra"])
        }
    }
}

extension VoiceTests {
    @Test func selectableTranscriptProvidesTheEditActionOnItsActualNativeMenu() throws {
        let app = NSApplication.shared
        let window = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 180, height: 80),
                             styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let view = TranscriptLine.TextView(frame: window.contentView!.bounds)
        window.contentView = view
        view.isEditable = false; view.isSelectable = true
        view.string = "synthetic selectable transcript"
        var calls = 0
        view.editLine = { calls += 1 }
        let event = try #require(NSEvent.mouseEvent(with: .rightMouseDown, location: .init(x: 12,y: 12),
            modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
            eventNumber: 1, clickCount: 1, pressure: 1))
        for _ in 0..<2 {
            let menu = try #require(view.menu(for: event))
            let matches = menu.items.filter { $0.title == "修改这段文字…" }
            #expect(matches.count == 1)
            let item = try #require(matches.first)
            #expect(item.target === view)
            let action = try #require(item.action)
            #expect(app.sendAction(action, to: item.target, from: item))
        }
        #expect(calls == 2 && !view.isEditable && view.isSelectable)
        #expect(!window.isVisible && !window.isKeyWindow)
    }

    @Test func editorSelectionIsCopiedFromTheDraftWithoutNeighbouringRecordings() throws {
        let draft = "保密👨‍👩‍👧‍👦航班号是甲乙，保密"
        let target = try #require(draft.range(of: "👨‍👩‍👧‍👦航班号"))
        let second = try #require(draft.range(of: "甲乙"))
        #expect(TranscriptEditor.selectedText(draft, TextSelection(range: target)) == "👨‍👩‍👧‍👦航班号")
        var ranges = RangeSet<String.Index>()
        ranges.insert(contentsOf: second)
        ranges.insert(contentsOf: target)
        let selection = TextSelection(ranges: ranges)
        #expect(TranscriptEditor.selectedText(draft, selection) == "👨‍👩‍👧‍👦航班号\n甲乙")
        #expect(TranscriptEditor.selectedText("", selection) == "")
        #expect(TranscriptEditor.selectedText(draft, TextSelection(insertionPoint: draft.startIndex)) == nil)
        #expect(TranscriptEditor.selectedText(draft, nil) == nil)
    }

    @Test func liveTranscriptKeepsOnlyAnUnchangedNativeSelection() throws {
        _ = NSApplication.shared
        let panel = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 220, height: 100),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        defer { panel.close() }
        let view = TranscriptLine.TextView(frame: panel.contentView!.bounds)
        panel.contentView = view
        view.isEditable = false; view.isSelectable = true
        let selection = TranscriptSelection()
        view.selection = selection
        var selectionEvents = 0
        view.onTextSelection = { selectionEvents += 1 }
        let original = "第一段 🎶 第二段"
        let selected = "🎶 第二"
        view.updateTranscript(original)
        let range = (original as NSString).range(of: selected)
        try #require(range.location != NSNotFound)
        view.setSelectedRange(range, affinity: .upstream, stillSelecting: false)
        #expect(selection.text == selected)
        #expect(selectionEvents == 1)
        view.updateTranscript(original + " 尾部持续识别")
        #expect(view.selectedRange() == range)
        #expect(selection.text == selected)
        #expect(selectionEvents == 1)
        // A revised prefix makes native coordinates ambiguous, even if the
        // new text is equally long. Do not silently copy the replacement.
        view.updateTranscript("第三段 🎶 第二段 尾部持续识别")
        #expect(selection.owner == nil)
        #expect(selection.text == nil)
        #expect(view.selectedRange().length == 0)
        #expect(selectionEvents == 1)
        #expect(!panel.isVisible && !panel.isKeyWindow)
    }

    @Test func transcriptContextMenuKeepsTheClickedRecordingResolver() throws {
        let app = NSApplication.shared
        let panel = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 260, height: 130),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        defer { panel.close() }
        let view = TranscriptLine.TextView(frame: panel.contentView!.bounds)
        panel.contentView = view
        view.isEditable = false; view.isSelectable = true
        view.string = "First recording\nSecond recording"
        view.setSelectedRange(NSRange(location: 0, length: 5))
        let container = try #require(view.textContainer)
        let layout = try #require(view.layoutManager)
        layout.ensureLayout(for: container)
        let second = (view.string as NSString).range(of: "Second")
        let glyphRange = layout.glyphRange(forCharacterRange: second, actualCharacterRange: nil)
        let rect = layout.boundingRect(forGlyphRange: glyphRange, in: container)
        let local = NSPoint(x: rect.midX + view.textContainerOrigin.x,
                            y: rect.midY + view.textContainerOrigin.y)
        let point = view.convert(local, to: nil)
        let clicked = view.characterIndexForInsertion(at: local)
        try #require(clicked >= second.location && clicked <= NSMaxRange(second))
        var offsets = [Int]()
        view.editAtOffset = { offset, _ in offsets.append(offset) }
        let event = try #require(NSEvent.mouseEvent(with: .rightMouseDown, location: point, modifierFlags: [],
            timestamp: 0, windowNumber: panel.windowNumber, context: nil, eventNumber: 2, clickCount: 1, pressure: 1))
        let menu = try #require(view.menu(for: event))
        let edit = try #require(menu.items.first { $0.title == "修改这段文字…" })
        let action = try #require(edit.action)
        // A live update between opening and choosing the menu must not change
        // the recording closure captured at the original context click.
        view.editAtOffset = { _, _ in offsets.append(-1) }
        #expect(app.sendAction(action, to: edit.target, from: edit))
        #expect(offsets == [clicked])
        #expect(!panel.isVisible && !panel.isKeyWindow)
    }

    @Test func failedStartsRetireTheDeviceRequestAndLeaveArchiveUsable() async throws {
        let dir = directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        var input: ScriptedInput?
        let module = VoiceModule(openStore: { try SaytileStore(directory: dir) }, makeInput: { _, update in
            let device = ScriptedInput(update)
            device.permissionDenied = true
            input = device
            return device
        })
        try module.start()
        await module.waitForTransition()
        await module.toggle(requestPermission: false)
        let device = try #require(input)
        #expect(device.captureIntent == nil && module.issue != nil)
        device.permissionDenied = false
        device.pendingStart = { [weak device] in device?.update(.interrupted("输入设备断开"), 0, nil) }
        await module.toggle(requestPermission: false)
        #expect(!device.resumeRequested && device.captureIntent == nil)
        #expect(module.issue == "输入设备断开")
        #expect(module.canPlayArchive)
        device.pendingStart = nil
        await module.toggle(requestPermission: false)
        #expect(module.isListening && device.captureIntent != nil && module.issue == nil)
        device.update(.interrupted("临时断开"), 0, nil)
        #expect(!module.canPlayArchive)
        let stop = try #require(module.interruptForHost(.session))
        await stop.value
        #expect(module.canPlayArchive && !device.resumeRequested)
        module.stop()
        await module.waitForTransition()
    }

    @Test func crossBoardPauseDisarmsStartupAndReconnectionWithoutClaimingLiveAudio() async throws {
        let dir = directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        var input: ScriptedInput?
        let module = VoiceModule(openStore: { try SaytileStore(directory: dir) }, makeInput: { _, update in
            let device = ScriptedInput(update)
            input = device
            device.pendingStart = { update(.starting, 0, nil) }
            return device
        })
        try module.start()
        await module.waitForTransition()
        await module.toggle(requestPermission: false)
        let device = try #require(input)
        #expect(!module.isListening && module.updateRequiresVoiceToFinish)
        #expect(module.canPauseFromButtonBoard && module.captureStatus == "正在启动收音")
        await module.pauseFromButtonBoard()
        #expect(module.capture == .paused && !device.resumeRequested)
        device.pendingStart = nil
        await module.toggle(requestPermission: false)
        #expect(module.isListening)
        device.update(.interrupted("等待输入设备"), 0, nil)
        #expect(!module.isListening && device.resumeRequested)
        #expect(module.canPauseFromButtonBoard && module.captureStatus == "收音中断")
        await module.pauseFromButtonBoard()
        await module.pauseFromButtonBoard()
        #expect(module.capture == .paused && !device.resumeRequested)
        #expect(device.permissionRequests == [false, false])
        device.update(.listening, 0, nil)
        device.update(.speaking, 0.8, nil)
        #expect(module.capture == .paused && !module.isListening && module.control.liveVoiceLevel == nil)
        #expect(!module.canPauseFromButtonBoard && module.captureStatus == "暂停")
        module.stop()
        await module.waitForTransition()
    }

    @Test func lateReadinessFailureCannotReplaceHostPause() async throws {
        let dir = directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let entered = AsyncStream<Void>.makeStream()
        var pending: CheckedContinuation<Void, Never>?
        let module = VoiceModule(openStore: { try SaytileStore(directory: dir) }, makeInput: { _, update in
            let device = ScriptedInput(update)
            device.pendingStart = {
                await withCheckedContinuation { pending = $0; entered.continuation.yield() }
                throw CocoaError(.fileReadNoPermission)
            }
            return device
        })
        var started = entered.stream.makeAsyncIterator()
        try module.start()
        await module.waitForTransition()
        let start = Task { await module.toggle(requestPermission: false) }
        _ = await started.next()
        let pause = module.interruptForHost(.fullscreen)
        await pause?.value
        pending?.resume()
        await start.value
        #expect(module.issue == VoiceHostInterruption.fullscreen.message)
        #expect(module.canPlayArchive && !module.isListening)
        module.stop()
        await module.waitForTransition()
    }

    @Test func aRetiredStartCannotClearANewSessionWaitingForItsOwnFirstPCM() async throws {
        let dir = directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let entered = AsyncStream<Void>.makeStream()
        var pending = [CheckedContinuation<Void, Never>]()
        let module = VoiceModule(openStore: { try SaytileStore(directory: dir) }, makeInput: { _, update in
            let device = ScriptedInput(update)
            device.pendingStart = { await withCheckedContinuation { pending.append($0); entered.continuation.yield() } }
            return device
        })
        var started = entered.stream.makeAsyncIterator()
        try module.start()
        await module.waitForTransition()
        let old = Task { await module.toggle(requestPermission: false) }
        _ = await started.next()
        module.stop()
        try module.start()
        await module.waitForTransition()
        let current = Task { await module.toggle(requestPermission: false) }
        _ = await started.next()
        pending[0].resume()
        await old.value
        let boundary = module.interruptForHost(.session)
        pending[1].resume()
        await current.value
        await boundary?.value
        #expect(boundary != nil)
        #expect(module.capture == .interrupted(VoiceHostInterruption.session.message))
        module.stop()
        await module.waitForTransition()
    }

    @Test func draftSaveAndDiscardSurviveStoreRetirementInUserOrder() async throws {
        let dir = directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try SaytileStore(directory: dir)
        let module = VoiceModule(openStore: { store }, makeInput: { _, callback in ScriptedInput(callback) })
        try module.start()
        await module.waitForTransition()
        let first = try await store.createRecording()
        let second = try await store.createRecording()
        await module.refresh()
        var release: CheckedContinuation<Void, Never>?
        let blocked = AsyncStream<Void>.makeStream()
        let barrier = try #require(module.queueEdit(failure: "fixture edit failed") { _ in
            await withCheckedContinuation { release = $0; blocked.continuation.yield() }
        })
        var ready = blocked.stream.makeAsyncIterator()
        _ = await ready.next()
        module.stageDraft(first.id, text: "draft one")
        module.stageDraft(second.id, text: "discard only this draft")
        // Each task enters its same-MainActor action before yielding at its queued write.
        let admitted = AsyncStream<Void>.makeStream()
        let saved = Task { admitted.continuation.yield(); return await module.saveEdit(first.id, text: "committed text") }
        let discarded = Task { admitted.continuation.yield(); return await module.discardDraft(second.id) }
        var signal = admitted.stream.makeAsyncIterator()
        _ = await signal.next(); _ = await signal.next()
        module.stop()
        await Task.yield()
        let resume = try #require(release)
        resume.resume()
        _ = await barrier.value
        _ = await saved.value
        _ = await discarded.value
        await module.waitForTransition()
        let reopened = try SaytileStore(directory: dir)
        #expect(try await reopened.recording(id: first.id)?.text == "committed text")
        #expect(try await reopened.loadDraft(recordingID: first.id) == nil)
        #expect(try await reopened.loadDraft(recordingID: second.id) == nil)
        try await reopened.close()
    }

    @Test func restartDrainsAnAdmittedPanelReadBeforeClosingTheFirstStore() async throws {
        let dir = directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        var opens = 0
        var retired = false
        let module = VoiceModule(openStore: {
            opens += 1
            return try SaytileStore(directory: dir)
        }, makeInput: { _, update in
            let device = ScriptedInput(update)
            device.onShutdown = { retired = true }
            return device
        })
        try module.start()
        await module.waitForTransition()
        await module.toggle(requestPermission: false)
        var release: CheckedContinuation<Void, Never>?
        let read = Task {
            try await module.withPanelRead { store in
                _ = try await store.listRecordings()
                await withCheckedContinuation { release = $0 }
                return try await store.panelRecordingCount(createdSince: .distantPast, includingIDs: [])
            }
        }
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while release == nil && ContinuousClock.now < deadline { await Task.yield() }
        let gate = try #require(release)
        module.stop()
        try module.start()
        while !retired && ContinuousClock.now < deadline { await Task.yield() }
        #expect(retired)
        #expect(opens == 1)
        gate.resume()
        #expect(try await read.value == 0)
        await module.waitForTransition()
        #expect(opens == 2 && module.issue == nil)
        module.stop()
        await module.waitForTransition()
    }

    @Test func recognitionNotificationBurstsReadOnceAndPreserveOnlyTheTrailingRead() {
        var batch = VoiceRecognitionRefreshBatch()
        let initial = batch.request()
        #expect(initial)
        for _ in 0..<1000 {
            let queued = batch.request()
            #expect(!queued)
        }
        batch.beginRead()
        let waitingBurstCovered = batch.finishRead()
        #expect(!waitingBurstCovered) // The waiting burst was already covered.

        let started = batch.request()
        #expect(started)
        batch.beginRead()
        for _ in 0..<1000 {
            let queued = batch.request()
            #expect(!queued)
        }
        let trailing = batch.finishRead()
        #expect(trailing) // All arrivals during the read imply one more.
        let next = batch.request()
        #expect(next)
        batch.beginRead()
        let finished = batch.finishRead()
        #expect(!finished)
        // A profile restart discards the old pending work (generation checks
        // protect the replaced state); the new profile can independently read.
        let beforeRestart = batch.request()
        #expect(beforeRestart)
        batch.beginRead()
        _ = batch.request()
        batch = VoiceRecognitionRefreshBatch()
        let afterRestart = batch.request()
        #expect(afterRestart)
        batch.beginRead()
        let restartedFinished = batch.finishRead()
        #expect(!restartedFinished)
    }

    @Test func lateInputAndRevisionNotificationsCannotSurviveRepeatedRestarts() async throws {
        let dir = directory(); defer { try? FileManager.default.removeItem(at: dir) }
        weak var device: ScriptedInput?
        var denied = true
        var openingError: String?
        let module = VoiceModule(openStore: {
            openingError = nil
            do { return try SaytileStore(directory: dir) }
            catch {
                openingError = String(describing: error)
                throw error
            }
        }, makeInput: { _, update in
            let input = ScriptedInput(update)
            input.permissionDenied = denied
            device = input
            return input
        })
        try module.start()
        for restart in 1...16 {
            await module.waitForTransition()
            await module.toggle()
            #expect(denied ? module.issue != nil && module.capture == .paused : module.capture == .listening)
            let old = try #require(device)
            NotificationCenter.default.post(name: .init("SaytileRecognitionUpdated"), object: nil)
            module.stop()
            try module.start()
            await module.waitForTransition()
            old.update(.speaking, 1, "retired input")
            #expect(old.closed)
            #expect(module.capture == .paused)
            #expect(module.issue == nil, "Restart \(restart), synthetic store reopen: \(openingError ?? "no error")")
            #expect(module.transcript.isEmpty)
            denied.toggle()
        }
        module.stop(); await module.waitForTransition()
        #expect(device == nil)
        let reopened = try SaytileStore(directory: dir)
        #expect(try await reopened.listRecordings().isEmpty)
        try await reopened.close()
    }

    @Test func acceptanceRecordsOnlyExplicitPauseAndTheDomainsOpenRecording() async throws {
        let dir = directory(); defer { try? FileManager.default.removeItem(at: dir) }
        let store = try SaytileStore(directory: dir)
        var input: ScriptedInput?, events: [String] = []
        let module = VoiceModule(openStore: { store }, makeInput: { _, update in
            let device = ScriptedInput(update); input = device; return device
        })
        module.acceptanceEvent = { events.append($0) }
        try module.start(); await module.waitForTransition(); await module.toggle()
        let recording = try await store.createRecording()
        let ticket = try await store.beginRecognition(recordingID: recording.id)
        input?.update(.speaking, 0.3, nil)
        await module.refresh()
        #expect(module.openRecordingIDs == [recording.id])
        _ = try await store.applyRecognition(ticket: ticket,text: "Synthetic result",isFinal: true)
        try await store.finishRecording(id: recording.id); try await store.finishRecognition(ticket: ticket)
        input?.update(.listening, 0, nil); await module.refresh()
        #expect(module.openRecordingIDs.isEmpty && module.control.state == .standby)
        #expect(try await store.latestFinalRevision(recordingID: recording.id)?.recordingID == recording.id)
        #expect(!events.contains("userPause"))
        await module.toggle()
        #expect(events.suffix(2) == ["userPause","captureState"])
        module.stop(); await module.waitForTransition()
    }

    @Test func freshVoiceStartupDoesNotPerformSQLiteOpenInline() async throws {
        let dir = directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let database = dir.appendingPathComponent("Saytile.sqlite")
        let module = VoiceModule(directory: dir, requireExistingPermissions: true)
        try module.start()
        // This assertion runs before yielding the UI actor. Previously
        // SQLite had already created and migrated the database at this point.
        #expect(!FileManager.default.fileExists(atPath: database.path))
        #expect(module.active)
        await module.waitForTransition()
        #expect(module.active && module.issue == nil)
        #expect(FileManager.default.fileExists(atPath: database.path))
        let recordings = try await module.withPanelRead { try await $0.listRecordings() }
        #expect(recordings.isEmpty)
        #expect(!module.isListening)
        module.stop()
        await module.waitForTransition()
    }

    @Test func retiringAnInFlightVoiceOpenClosesItsStoreBeforeRestart() async throws {
        let dir = directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let seed = try SaytileStore(directory: dir)
        let row = try await seed.createRecording()
        try await seed.finishRecording(id: row.id)
        try await seed.saveDraft(recordingID: row.id, text: "保留的资料")
        try await seed.close()
        var opens = 0
        let entered = AsyncStream<Void>.makeStream()
        let release = AsyncStream<Void>.makeStream()
        let module = VoiceModule(openStore: {
            opens += 1
            let opened = try SaytileStore(directory: dir)
            if opens == 1 {
                entered.continuation.yield()
                for await _ in release.stream { break }
            }
            return opened
        }, makeInput: { _, update in
            Issue.record("Opening and retiring a store must not start audio")
            return ScriptedInput(update)
        })
        try module.start()
        var gate = entered.stream.makeAsyncIterator()
        _ = await gate.next()
        module.stop()
        try module.start()
        #expect(opens == 1)
        release.continuation.yield()
        release.continuation.finish()
        entered.continuation.finish()
        await module.waitForTransition()
        #expect(opens == 2)
        #expect(module.active && module.issue == nil)
        let savedDraft = try await module.withPanelRead { try await $0.loadDraft(recordingID: row.id) }
        #expect(savedDraft == "保留的资料")
        module.stop()
        await module.waitForTransition()
        let again = try SaytileStore(directory: dir)
        #expect(try await again.loadDraft(recordingID: row.id) == "保留的资料")
        try await again.close()
    }

}
