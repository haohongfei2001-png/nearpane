import AppKit
import NearpaneCore

/// Small companion check inside the existing, isolated full-Host R4 run.
/// The ordinary adapters stay live throughout the original window operations.
@MainActor final class IndependentStageModuleAcceptance {
    static let moduleIDs: Set<String> = [BuiltinCatalog.screenshots,
        BuiltinCatalog.lyrics, BuiltinCatalog.memo, BuiltinCatalog.tasks, BuiltinCatalog.desktop]
    static var completeBuild: Bool {
        #if canImport(NearpaneVoice) && canImport(NearpaneTray) && canImport(NearpaneLyricsModule)
        true
        #else
        false
        #endif
    }
    static var hosted: Bool {
        let environment = ProcessInfo.processInfo.environment
        return environment["GITHUB_ACTIONS"] == "true" && environment["RUNNER_ENVIRONMENT"] == "github-hosted" &&
            environment["GITHUB_REPOSITORY"] == "haohongfei2001-png/nearpane"
    }
    static func requested(scenario: IndependentStageAcceptance.ProductScenario, signed: Bool,
                          completeBuild: Bool = IndependentStageModuleAcceptance.completeBuild,
                          hosted: Bool = IndependentStageModuleAcceptance.hosted) -> Bool {
        scenario == .full && !signed && completeBuild && hosted
    }

    struct Failure: Error, CustomStringConvertible { let description: String }
    private let modules: EmbeddedModules, host: HostSession, support: URL, nonce: UUID
    let requiresNativeTaskResponse: Bool
    private let restoring: Bool
    private var note: SidebarNotebook.Record?, task: SidebarNotebook.Record?
    private var notebookID: UUID?
    private var selections = 0
    private(set) var report: [String: Any] = ["status": "RUNNING", "moduleIDs": IndependentStageModuleAcceptance.moduleIDs.sorted(),
        "scope": "real module startup, concurrent R4 inputs, one task control, isolated notebook readback and shutdown",
        "musicPlayback": "NOT_RUN", "screenshotCapture": "NOT_RUN", "fileImport": "NOT_RUN"]

    init(modules: EmbeddedModules, host: HostSession, support: URL, nonce: UUID, purpose: String?) {
        self.modules = modules; self.host = host; self.support = support; self.nonce = nonce
        restoring = ["hostCrash", "hostRestart", "restartLifecycle"].contains(purpose ?? "")
        requiresNativeTaskResponse = purpose == nil || purpose == "product"
    }
    private func fail(_ reason: String) -> Failure {
        if report["status"] as? String != "FAIL" { report["reason"] = reason }
        report["status"] = "FAIL"
        return Failure(description: reason)
    }
    private func running() -> [String: Any] {
        let states = Dictionary(uniqueKeysWithValues: Self.moduleIDs.map {
            ($0, host.registry.states[$0]?.rawValue ?? "unregistered")
        })
        let instances = host.bus.moduleSnapshots.filter { Self.moduleIDs.contains($0.key) }.mapValues { $0.instanceID.uuidString }
        var row: [String: Any] = ["uptime": ProcessInfo.processInfo.systemUptime, "states": states, "instances": instances]
        #if canImport(NearpaneVoice) && canImport(NearpaneTray) && canImport(NearpaneLyricsModule)
        let lyrics = modules.lyrics
        let live = modules.tray.active && modules.tray.connected && !modules.tray.connecting &&
            lyrics?.requested == true && lyrics?.module.isPresented == true &&
            lyrics?.module.model.ownsSession == true && modules.notebook.readable && !modules.notebook.hasUnsavedChanges
        row["screenshotConnected"] = modules.tray.connected
        row["retiredFileBoardAbsent"] = states[BuiltinCatalog.files] == nil && host.registry.states[BuiltinCatalog.files] == nil
        row["musicOwnsSession"] = lyrics?.module.model.ownsSession ?? false
        row["musicStatus"] = lyrics?.status ?? "unavailable"
        row["musicPresentedHeight"] = lyrics?.height ?? 0
        row["notebookReadable"] = modules.notebook.readable
        row["notebookID"] = modules.notebook.contents.notebookID.uuidString
        row["running"] = host.isRunning && live && instances.count == Self.moduleIDs.count && Self.moduleIDs.allSatisfy {
            host.registry.states[$0] == .resident || host.registry.states[$0] == .expanded
        }
        #else
        row["running"] = false
        #endif
        return row
    }
    func start() async throws {
        guard Self.moduleIDs.subtracting([BuiltinCatalog.desktop]).allSatisfy({ modules.factories[$0] != nil }),
              modules.windowPreviews.currentDesktop != nil, let resources = Bundle.main.resourceURL else {
            throw fail("fullHostCompanionAdaptersUnavailable")
        }
        let missing = ["MediaRemote/mediaremote-adapter.pl", "MediaRemote/MediaRemoteAdapter.framework/MediaRemoteAdapter",
                       "Riftlet_RiftletAdapters.bundle/Contents/Resources"].filter {
            !FileManager.default.fileExists(atPath: resources.appendingPathComponent($0).path)
        }
        report["missingResources"] = missing
        guard missing.isEmpty else { throw fail("fullHostCompanionResourcesUnavailable") }
        let notebook = modules.notebook
        let noteText = "Nearpane isolated R4 note " + nonce.uuidString
        let taskText = "Nearpane isolated R4 task " + nonce.uuidString
        guard notebook.activate() else { throw fail("companionNotebookUnavailable") }
        if !restoring {
            guard notebook.records.allSatisfy({ $0.isEmpty }), let id = notebook.ensureCurrentWritingBlock(),
                  notebook.updateRecord(id, body: noteText), notebook.appendTaskBlock(body: taskText) != nil else {
                throw fail("companionIsolatedContentUnavailable")
            }
        }
        let notes = notebook.notebookRecords.filter { $0.body == noteText }
        let tasks = notebook.taskRecords.filter { $0.body == taskText }
        guard notes.count == 1, tasks.count == 1 else { throw fail("companionOriginalRecordsUnavailable") }
        note = notes[0]; task = tasks[0]; notebookID = notebook.contents.notebookID
        report["restoredOriginalRecords"] = restoring
        report["noteID"] = notes[0].id.uuidString; report["taskID"] = tasks[0].id.uuidString
        let until = ContinuousClock.now.advanced(by: .seconds(8))
        var state = running()
        while state["running"] as? Bool != true, ContinuousClock.now < until,
              !Self.moduleIDs.contains(where: { host.registry.states[$0] == .degraded }) {
            try await Task.sleep(for: .milliseconds(50))
            state = running()
        }
        report["startup"] = state
        guard state["running"] as? Bool == true, recordsPersisted() else { throw fail("companionStartupUnconfirmed") }
    }
    func observeR4(_ phase: String) throws {
        let state = running()
        report["latestConcurrentRead"] = state; report["latestR4Step"] = phase
        guard state["running"] as? Bool == true else { throw fail("companionStoppedDuringR4") }
        selections += 1; report["confirmedR4SelectionsWhileRunning"] = selections
    }
    /// An AX action may remove the target row before its acknowledgement
    /// returns. Never replay a toggle. A transport error is not a pass: only
    /// an identified, issued action can proceed to state and disk verification.
    static func taskPressIdentified(_ input: [String: Any], identifier: String, nonce: UUID) -> Bool {
        guard input["issued"] as? Bool == true,
              (input["nonce"] as? String).flatMap(UUID.init(uuidString:)) == nonce,
              input["selectedIdentifier"] as? String == identifier,
              let pre = input["prePress"] as? [String: Any],
              pre["identifier"] as? String == identifier,
              ["verifiedControl", "sameOriginalElement", "sameRetainedPanel", "enabled",
               "windowMatches", "ownerMatches", "insidePanel"].allSatisfy({ pre[$0] as? Bool == true }),
              let code = (input["processExit"] as? NSNumber)?.intValue else { return false }
        if input["status"] as? String == "ISSUED" {
            return code == 0 && input["axError"] as? Int == 0
        }
        return input["status"] as? String == "UNKNOWN" && code == 2 &&
            input["reason"] as? String == "accessibilityPressReturnedError" &&
            input["axError"] as? Int == Int(AXError.failure.rawValue)
    }

    func exerciseTask(heldGroups: Int, press: @MainActor (String) async -> [String: Any]) async throws {
        guard let note, let task, heldGroups > 0 else { throw fail("companionTaskRequiresLiveR4Group") }
        let identifier = "task-board-toggle-" + task.id.uuidString
        let before = modules.notebook.taskRevision
        let started = ProcessInfo.processInfo.systemUptime
        guard modules.notebook.record(task.id) == task, modules.notebook.record(note.id) == note else {
            throw fail("companionOriginalRecordsChanged")
        }
        let input = await press(identifier)
        report["taskControl"] = input
        guard Self.taskPressIdentified(input, identifier: identifier, nonce: nonce),
              let inputTime = input["inputUptime"] as? Double, inputTime.isFinite, inputTime >= started,
              let returned = input["actionReturnedUptime"] as? Double, returned >= inputTime,
              returned <= ProcessInfo.processInfo.systemUptime else { throw fail("companionVisibleTaskControlUnavailable") }
        let until = ContinuousClock.now.advanced(by: .seconds(1))
        while modules.notebook.record(task.id)?.isCompleted == task.isCompleted, ContinuousClock.now < until {
            try await Task.sleep(for: .milliseconds(10))
        }
        guard let changed = modules.notebook.record(task.id), changed.isCompleted != task.isCompleted,
              (changed.completedAt != nil) == changed.isCompleted,
              modules.notebook.taskRevision == before &+ 1,
              changed.body == task.body, modules.notebook.record(note.id) == note else {
            throw fail("companionNativeTaskResponseUnconfirmed")
        }
        self.task = changed
        guard await modules.notebook.finishSaving(), modules.notebook.taskRevision == before &+ 1,
              recordsPersisted() else {
            throw fail("companionNativeTaskSaveUnconfirmed")
        }
        report["taskResponse"] = ["status": "PASS", "heldGroups": heldGroups,
            "inputToReadbackMS": (ProcessInfo.processInfo.systemUptime - inputTime) * 1000,
            "timing": "observationUpperBound",
            "transportAcknowledged": input["status"] as? String == "ISSUED",
            "singleTaskRevision": true, "originalNoteUnchanged": true, "taskCompletionPersisted": true]
    }
    private func recordsPersisted() -> Bool {
        guard let note, let task, let notebookID else { return false }
        let disk = SidebarNotebook(directory: support, migrateOnLoad: false)
        return disk.readable && disk.contents.notebookID == notebookID &&
            disk.record(note.id) == note && disk.record(task.id) == task
    }
    func prepareToStop() {
        let state = running()
        report["beforeStop"] = state
        if state["running"] as? Bool != true { _ = fail("companionStoppedBeforeHostShutdown") }
        if !modules.prepareNotebookShutdown() { _ = fail("companionNotebookShutdownUnconfirmed") }
    }
    func finish() -> Bool {
        let states = Dictionary(uniqueKeysWithValues: Self.moduleIDs.map {
            ($0, host.registry.states[$0]?.rawValue ?? "unregistered")
        })
        var stopped = !host.isRunning && Self.moduleIDs.allSatisfy {
            host.registry.states[$0] == .disabled && host.bus.moduleSnapshots[$0] == nil
        }
        #if canImport(NearpaneVoice) && canImport(NearpaneTray) && canImport(NearpaneLyricsModule)
        stopped = stopped && !modules.tray.active && !modules.tray.connected &&
            modules.lyrics?.requested == false && modules.lyrics?.module.isPresented == false &&
            modules.lyrics?.module.model.ownsSession == false && !modules.notebook.isUsingBoard && !modules.notebook.isUsingTasksBoard
        #endif
        let persisted = recordsPersisted()
        report["shutdown"] = ["stopped": stopped, "states": states, "originalRecordsPersisted": persisted]
        let response = !requiresNativeTaskResponse || ((report["taskResponse"] as? [String: Any])?["status"] as? String == "PASS")
        let passed = report["status"] as? String != "FAIL" && stopped && persisted && selections > 0 && response
        if passed { report["status"] = "PASS" }
        else if report["status"] as? String != "FAIL" { _ = fail("companionLifecycleUnconfirmed") }
        return passed
    }
}
