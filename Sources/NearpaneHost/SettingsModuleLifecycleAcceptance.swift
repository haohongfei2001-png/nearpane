#if DEBUG && canImport(SaytileKit) && canImport(RiftletCore)
import AppKit
import CryptoKit
import Foundation
import NearpaneCore
import NearpaneUI

/// Extends the existing executable-bound settings fixture. The local ZIPs have
/// real payloads, hashes, manifests and ad-hoc seals; they do not qualify release signing.
@MainActor
enum SettingsModuleLifecycleAcceptance {
    typealias Facts = [String: Any]
    struct Report { var checks: [Facts]; var pictures: [Facts] }
    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    static func prepareInstallation(_ session: NativeAcceptanceSession) async throws -> OfficialModuleStore {
        guard ProcessInfo.processInfo.environment["NEARPANE_SETTINGS_EXPERIENCE"] == session.directory.lastPathComponent,
              Bundle.main.bundleIdentifier == "com.holdsnow.nearpane.alpha",
              let resources = Bundle.main.resourceURL else { throw Failure("The settings module fixture is not isolated.") }
        let fixture = session.directory.appendingPathComponent("settings-module-packages", isDirectory: true)
        let catalog = try await Task.detached {
            try Self.buildArchives(at: fixture, resources: resources)
        }.value
        let moduleRoot = session.support.appendingPathComponent("Nearpane/Modules")
        let store = OfficialModuleStore(root: moduleRoot,
            catalog: catalog, hostBuild: PublicReleasePreset.build, bundledDirectory: fixture,
            verifySignature: { bundle, item in
                // The production trust check is not weakened: only this DEBUG
                // instance substitutes an explicit local ad-hoc fixture seal.
                guard bundle.path.hasPrefix(moduleRoot.path + "/"),
                      bundle.lastPathComponent == item.bundleName else { throw OfficialModuleError.unsafePath }
                try Self.runTool("/usr/bin/codesign", ["--verify", "--deep", "--strict", bundle.path])
            }, fetch: { _ in throw OfficialModuleError.unavailable })
        await store.prepare(seedScreenshots: true)
        for id in [BuiltinCatalog.lyrics, BuiltinCatalog.screenshots] {
            guard store.isInstalled(id), await store.permitsStart(id) else { throw Failure("Fixture installation failed: " + id) }
        }
        let evidence = try catalog.modules.map { item -> Facts in
            let receipt = moduleRoot.appendingPathComponent("Installed/" + item.id + "/install-receipt.json")
            return ["id": item.id, "archiveSHA256": item.sha256, "archiveByteCount": item.byteCount,
                    "receiptReadFromInstallerOutput": try JSONSerialization.jsonObject(with: Data(contentsOf: receipt))]
        }
        let output = session.directory.appendingPathComponent("settings-experience", isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: [
            "scope": "Actual local ZIP installation through OfficialModuleStore; generated ad-hoc signature trust only",
            "networkRequests": 0, "forgedInstallReceipts": false, "installations": evidence
        ], options: [.prettyPrinted, .sortedKeys]).write(to: output.appendingPathComponent("module-installation-fixture.json"))
        return store
    }

    nonisolated private static func runTool(_ path: String, _ arguments: [String]) throws {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: path)
        task.arguments = arguments
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.standardError
        try task.run()
        task.waitUntilExit()
        guard task.terminationStatus == 0 else {
            throw NSError(domain: "NearpaneSettingsFixture", code: Int(task.terminationStatus),
                userInfo: [NSLocalizedDescriptionKey: "Fixture tool failed: " + path])
        }
    }

    nonisolated private static func buildArchives(at root: URL, resources: URL) throws -> OfficialModuleCatalog {
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        var artifacts: [[String: Any]] = []
        for (id, slug, bundleName, resourceName) in [
            (BuiltinCatalog.lyrics, "lyrics", "LyricTile.nearmodule", "MediaRemote"),
            (BuiltinCatalog.screenshots, "riftlet", "Riftlet.nearmodule", "Riftlet_RiftletAdapters.bundle")
        ] {
            let bundle = root.appendingPathComponent(bundleName, isDirectory: true)
            let contents = bundle.appendingPathComponent("Contents", isDirectory: true)
            let destination = contents.appendingPathComponent("Resources", isDirectory: true)
            try fm.createDirectory(at: destination, withIntermediateDirectories: true)
            try fm.copyItem(at: resources.appendingPathComponent(resourceName),
                            to: destination.appendingPathComponent(resourceName))
            let identifier = "com.holdsnow.nearpane.module." + slug
            let info: [String: Any] = [
                "CFBundleIdentifier": identifier, "CFBundlePackageType": "BNDL",
                "CFBundleShortVersionString": PublicReleasePreset.version,
                "CFBundleVersion": String(PublicReleasePreset.build), "NearpaneModuleID": id,
                "NearpaneMinimumHostBuild": PublicReleasePreset.build, "NearpaneMaximumHostBuild": PublicReleasePreset.build
            ]
            try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
                .write(to: contents.appendingPathComponent("Info.plist"))
            try runTool("/usr/bin/codesign", ["--force", "--deep", "--sign", "-", "--timestamp=none", bundle.path])
            let archiveName = "Nearpane-\(PublicReleasePreset.version)-\(PublicReleasePreset.build)-\(slug).zip"
            let archive = root.appendingPathComponent(archiveName)
            // Match public-release.py's module archive format: no AppleDouble
            // entries outside the single bundle accepted by the real unpacker.
            try runTool("/usr/bin/ditto", ["-c", "-k", "--keepParent", "--norsrc", "--noextattr", "--noacl",
                                         bundle.path, archive.path])
            let bytes = try Data(contentsOf: archive)
            artifacts.append([
                "id": id, "bundleIdentifier": identifier, "version": PublicReleasePreset.version,
                "bundleName": bundleName, "archiveName": archiveName, "sha256": digest(bytes), "byteCount": bytes.count,
                "url": "https://github.com/haohongfei2001-png/nearpane/releases/download/nearpane-modules-\(PublicReleasePreset.version)-\(PublicReleasePreset.build)/\(archiveName)",
                "teamID": PublicReleasePreset.teamID, "minimumHostBuild": PublicReleasePreset.build,
                "maximumHostBuild": PublicReleasePreset.build, "preinstalled": true
            ])
        }
        let bytes = try JSONSerialization.data(withJSONObject: [
            "format": 1, "hostBuild": PublicReleasePreset.build, "modules": artifacts
        ], options: [.prettyPrinted, .sortedKeys])
        try bytes.write(to: root.appendingPathComponent("fixture-catalog.json"))
        return try JSONDecoder().decode(OfficialModuleCatalog.self, from: bytes)
    }

    nonisolated private static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    struct ScreenshotBookmark {
        let tile: String
        let heading: String
        let title: String

        init?(tile: String?, title: String?) {
            let prefix = "archive-capture-"
            guard let tile, tile.hasPrefix(prefix),
                  let id = UUID(uuidString: String(tile.dropFirst(prefix.count))),
                  let title, title.hasPrefix("截图 ") else { return nil }
            self.tile = tile
            heading = "screenshot-detail-title-" + id.uuidString
            self.title = title
        }

        func matches(_ nodes: [Facts]) -> Bool {
            nodes.contains { $0["identifier"] as? String == "screenshot-library-copy" } &&
            nodes.contains { row in
                row["identifier"] as? String == heading &&
                ["AXHeading", "AXStaticText"].contains(row["role"] as? String ?? "") &&
                ["label", "title", "value"].contains { row[$0] as? String == title }
            }
        }
    }

    static func run(session: NativeAcceptanceSession, host: HostSession, modules: EmbeddedModules,
                    navigation: SettingsNavigation, window: NSWindow, output: URL,
                    screenshot: ScreenshotBookmark) async throws -> Report {
        var checks: [Facts] = []
        var pictures: [Facts] = []
        var finished = false
        defer {
            let report: Facts = ["schema": 1, "status": finished ? "PASS" : "FAIL",
                "sourceCommit": Bundle.main.object(forInfoDictionaryKey: "NearpaneUnifiedWorkbenchCommit") as? String ?? "unknown",
                "fixtureSession": session.directory.lastPathComponent,
                "scope": "Native module switches, read-only archives, restored bookmarks, order menus and recovery from a legacy removal using bundled resources",
                "excluded": "Network downloads and official release signature qualification",
                "checks": checks, "screenshots": pictures]
            if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
                try? data.write(to: output.appendingPathComponent("native-module-lifecycle-receipt.json"), options: .atomic)
            }
        }
        func require(_ name: String, _ passed: Bool, _ details: Facts = [:]) throws {
            checks.append(details.merging(["check": name, "passed": passed]) { _, new in new })
            guard passed else { throw Failure(name + " failed; see native-module-lifecycle-receipt.json") }
        }
        func enabled(_ id: String) -> Bool {
            host.registry.preferences.contains { $0.id == id && $0.enabled }
        }
        func has(_ id: String) -> Bool {
            if searchPlaceholders[id] != nil { return nativeSearchField(id, in: window) != nil }
            return UnifiedWorkbenchAcceptance.containsAccessibilityIdentifier(id, in: window)
        }
        func fieldValue(_ id: String) -> String? {
            guard let field = nativeSearchField(id, in: window) else { return nil }
            return field.currentEditor()?.string ?? field.stringValue
        }
        func action(_ id: String, _ name: String, expected: () -> Bool) async throws {
            if id.hasPrefix("module-") { try await revealControl(id, in: window) }
            let result = try await UnifiedWorkbenchAcceptance.performSettingsAction(id, in: window,
                diagnostics: output, expecting: expected)
            try require(name, result.passed, result.diagnostic.merging(["identifier": id]) { _, new in new })
        }
        func image(_ name: String) async throws {
            pictures.append(try await UnifiedWorkbenchAcceptance.capture(window, name: name, to: output))
        }
        func openArchive(_ page: String) async throws {
            if navigation.selectedSectionIdentifier == "settings" {
                try await action("main-go-back", "exit-settings-for-" + page) { navigation.selectedSectionIdentifier != "settings" }
            }
            if navigation.selectedPageIdentifier != page {
                try await action("settings-nav-" + page, "open-archive-" + page) { navigation.selectedPageIdentifier == page }
            }
        }
        func openModules(_ suffix: String) async throws {
            try await action("main-nav-modules", "open-modules-" + suffix) { navigation.selectedPageIdentifier == "modules" }
        }

        guard let installation = modules.installation else { throw Failure("The installed-module fixture is missing.") }
        let musicReady = await installation.permitsStart(BuiltinCatalog.lyrics)
        let screenshotsReady = await installation.permitsStart(BuiltinCatalog.screenshots)
        try require("local-zip-installations-ready", musicReady && screenshotsReady,
            ["catalog": "settings-module-packages/fixture-catalog.json", "signatureScope": "Local ad-hoc fixture seals"])
        func receipt(_ id: String) throws -> String {
            let url = installation.root.appendingPathComponent("Installed/" + id + "/install-receipt.json")
            return digest(try Data(contentsOf: url))
        }
        let screenshots = BuiltinCatalog.screenshots
        let music = BuiltinCatalog.lyrics
        let initialReceipts = try [music: receipt(music), screenshots: receipt(screenshots)]
        // Generate user content only in the isolated settings profile.
        guard modules.quickNotesActivate(), let note = modules.quickNotesAppendTextBlock(),
              modules.quickNotesUpdateRecord(note, body: "Lifecycle note — preserve this exact saved text."),
              let task = modules.quickNotesAppendTaskBlock("Lifecycle task — preserve completion and text."),
              let otherTask = modules.quickNotesAppendTaskBlock("Unrelated task content remains intact."),
              modules.quickNotesSetCompleted(otherTask, completed: true),
              await modules.finishNotebookSaving() else { throw Failure("Could not prepare durable notebook fixtures.") }
        // A dormant 0.0.18 fixture must survive without starting a file service.
        let files = session.support.appendingPathComponent("Nearpane/Tray Files", isDirectory: true)
        guard files.path.hasPrefix(session.support.path + "/") else { throw Failure("File fixture path is not isolated.") }
        for name in ["Lifecycle-document.txt", "Unrelated-document.txt"] {
            let directory = files.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try Data(("Preserved fixture bytes: " + name + "\n").utf8).write(to: directory.appendingPathComponent(name))
        }
        let originalNotes = modules.quickNotesVerificationState
        let payloads = try userPayloads(in: session.support, files: files)
        try require("nonempty-user-payload-baseline", payloads.keys.contains { $0.hasSuffix(".png") }
            && payloads.keys.contains { $0.hasSuffix("sidebar-notebook.json") }
            && payloads.keys.contains { $0.hasSuffix("Lifecycle-document.txt") }, ["sha256": payloads])

        func readDisabledArchive(_ id: String, page: String, stage: String) async throws {
            let name = "lifecycle-" + page + "-" + stage
            try await action("settings-nav-" + page, name + "-open") {
                navigation.selectedSectionIdentifier == "library" && navigation.selectedPageIdentifier == page
            }
            if id == screenshots {
                try await action(screenshot.tile, name + "-open-original") {
                    screenshot.matches(UnifiedWorkbenchAcceptance.nativeAccessibilityDiagnostics(in: window))
                }
            } else {
                _ = await waitUntil { writingHistoryContainsFixture(id, in: window) }
            }
            try await image(name)
            let snapshot = UnifiedWorkbenchAcceptance.nativeIdentifierSnapshot(in: window, includeDiagnostics: true)
            let readable = id == screenshots ? screenshot.matches(snapshot.diagnostics)
                : writingHistoryContainsFixture(id, in: window)
            try JSONSerialization.data(withJSONObject: snapshot.diagnostics, options: [.prettyPrinted, .sortedKeys])
                .write(to: output.appendingPathComponent(name + "-accessibility.json"), options: .atomic)
            let editing = ["notebook-editor-document", "tasks-add", "screenshot-library-delete",
                           "screenshot-archive-delete-selected", "screenshot-library-restore", "module-history-close"]
            try require(name + "-read-only", readable && window.attachedSheet == nil &&
                snapshot.ids.contains("retained-history-" + id) && snapshot.ids.isDisjoint(with: editing) &&
                !enabled(id) && host.hasSavedModuleState(id, enabled: false) &&
                (id != screenshots || (!modules.tray.active && !modules.tray.connected)),
                ["page": page, "originalContentVisible": readable, "diagnostics": name + "-accessibility.json"])
            try await openModules(stage + "-" + id)
            try require(name + "-data-preserved", try userPayloads(in: session.support, files: files) == payloads && !enabled(id))
        }

        for (id, page, content, search) in [
            (BuiltinCatalog.memo, "memoArchive", "notebook-editor-document", "notebook-search"),
            (BuiltinCatalog.tasks, "tasksArchive", "tasks-search", "tasks-search"),
            (BuiltinCatalog.screenshots, "screenshotArchive", "screenshot-library-copy", "")
        ] {
            try require("enabled-before-lifecycle-" + id, enabled(id))
            try await openArchive(page)
            if id == BuiltinCatalog.memo {
                // Exercise the real event path once. SwiftUI's native field
                // omits its declared identifier, so read its public placeholder.
                let opening = try await clickNativeButton("notebook-show-search", in: window, output: output) {
                    has("notebook-search")
                }
                try await image("lifecycle-notebook-search-expanded")
                try require("show-notebook-bookmark-search", opening["passed"] as? Bool == true, opening)
            }
            if !search.isEmpty {
                let typed = try await enterSearch("Lifecycle", identifier: search, in: window, output: output)
                try require("native-bookmark-set-" + id, typed && fieldValue(search) == "Lifecycle")
            } else {
                // Navigation commits before the async archive read. Re-selecting a
                // tile here would conceal a lost bookmark on a slow machine.
                var samples = 0
                var nodes: [Facts] = []
                let ready = await waitUntil {
                    samples += 1
                    nodes = UnifiedWorkbenchAcceptance.nativeAccessibilityDiagnostics(in: window)
                    return screenshot.matches(nodes)
                }
                if !ready { try await image("lifecycle-screenshot-not-restored") }
                try require("same-screenshot-on-archive-reentry", ready,
                    ["samples": samples, "expected": screenshot.heading,
                     "observed": nodes.compactMap { $0["identifier"] as? String }.filter {
                         $0.hasPrefix("screenshot-detail-title-") || $0.hasPrefix("archive-capture-") || $0 == content
                     }])
            }
            try require("warehouse-open-" + id, has(content))
            try await image("lifecycle-" + page + "-before")
            try await openModules("disable-" + id)
            if DualSurfacePolicy.hasButton(id) {
                try await revealControl("module-open-" + id, in: window)
                // A host-built-in module cannot be uninstalled, but its
                // enabled rail button can have an order-only native menu.
                // Verify the actual popup contents, not absence of all menus.
                let before = host.registry.preferences
                let order = before.filter {
                    $0.enabled && DualSurfacePolicy.hasButton($0.id) &&
                        (!PublicReleasePreset.moduleIDs.contains($0.id) || installation.isInstalled($0.id))
                }.map(\.id)
                if order.count > 1, let index = order.firstIndex(of: id) {
                    let expectedOrder = ["上移": index > 0, "下移": index + 1 < order.count]
                    var inspected = try await exerciseModuleMenu(in: window, id: id, output: output,
                                                                expectedOrderOnly: expectedOrder)
                    let unchanged = before == host.registry.preferences
                    inspected["preferencesUnchanged"] = unchanged
                    try require("builtin-has-no-delete-" + id, inspected["passed"] as? Bool == true &&
                                unchanged && window.attachedSheet == nil &&
                                !has("module-uninstall-" + id), inspected)
                } else {
                    var row: ModuleRow?
                    _ = await waitUntil { row = nativeModuleRow(id, in: window); return row != nil }
                    try require("builtin-has-no-delete-" + id, row?.menus.isEmpty == true
                        && !has("module-uninstall-" + id), row?.diagnostic ?? ["moduleRowFound": false])
                }
            }
            // Observe completion in the original single-action deadline, then
            // re-open the file independently. Never flush, retry or replay here.
            try await action("module-enabled-" + id, "native-disable-" + id) {
                !enabled(id) && host.hasSavedModuleState(id, enabled: false)
            }
            let disabled = try await FileConfigurationStore(url: session.support.appendingPathComponent("Nearpane/host-configuration.json")).load()
            try require("disabled-state-persisted-" + id, disabled.modules.contains { $0.id == id && !$0.enabled })
            try await readDisabledArchive(id, page: page, stage: "disabled")
            if id == screenshots {
                try require("disabled-retains-bundled-resources", try receipt(id) == initialReceipts[id] &&
                    installation.isInstalled(id) && !has("module-download-" + id))
            }
            try await action("module-enabled-" + id, "native-reenable-" + id) {
                enabled(id) && host.registry.states[id] == .resident && host.hasSavedModuleState(id, enabled: true)
            }
            let restored = try await FileConfigurationStore(url: session.support.appendingPathComponent("Nearpane/host-configuration.json")).load()
            try require("reenabled-state-persisted-" + id, restored.modules.contains { $0.id == id && $0.enabled })
            try await openArchive(page)
            if id == BuiltinCatalog.memo {
                let samples = try await UnifiedWorkbenchAcceptance.observeUnforcedFrames(window, name: "saved-search", to: output)
                pictures.append(contentsOf: samples)
                try require("no-completion-window-over-restored-reading", samples.count == 4 &&
                    samples.allSatisfy { ($0["frontLayer101"] as? [String])?.isEmpty == true },
                    ["observation": "saved-search-frames.json"])
            }
            var restoredNodes: [Facts] = []
            var bookmarkRestored = false
            var restoredSearch: String?
            var contentRestored = false
            var contentCheck = ""
            var contentFacts: Facts = [:]
            func observeRestoration() -> Bool {
                restoredNodes = UnifiedWorkbenchAcceptance.nativeAccessibilityDiagnostics(in: window)
                func contains(_ identifier: String) -> Bool {
                    restoredNodes.contains { $0["identifier"] as? String == identifier }
                }
                func containsText(_ text: String) -> Bool {
                    restoredNodes.contains { row in
                        ["label", "title", "value"].contains { (row[$0] as? String)?.contains(text) == true }
                    }
                }
                let contentPresent = searchPlaceholders[content] != nil
                    ? nativeSearchField(content, in: window) != nil : contains(content)
                if id == BuiltinCatalog.memo {
                    // Returning to a result restores a readable query. Only
                    // explicitly resuming the search may create a field editor.
                    restoredSearch = restoredNodes.first {
                        $0["identifier"] as? String == "notebook-resume-search" && $0["value"] as? String == "Lifecycle"
                    }?["value"] as? String
                } else {
                    restoredSearch = search.isEmpty ? nil : fieldValue(search)
                }
                bookmarkRestored = contentPresent && (search.isEmpty || restoredSearch == "Lifecycle")
                if id == BuiltinCatalog.memo {
                    bookmarkRestored = bookmarkRestored && !has(search)
                    let hit = contains("notebook-search-count") && containsText("1 / 1")
                    let text = containsText("Lifecycle note — preserve this exact saved text.")
                    contentCheck = "notebook-bookmark-search-result-retained"
                    contentRestored = hit && text
                    contentFacts = ["originalSearchResultPresent": hit, "originalTextPresent": text]
                } else if id == BuiltinCatalog.tasks {
                    let editors = taskEditorObservations(in: window)
                    let target = editors.filter { $0["identifier"] as? String == "task-board-editor-" + task.uuidString
                        && $0["visible"] as? Bool == true }
                    let originalText = target.count == 1 && target[0]["value"] as? String == "Lifecycle task — preserve completion and text."
                    let unrelatedAbsent = !editors.contains { $0["identifier"] as? String == "task-board-editor-" + otherTask.uuidString
                        && $0["visible"] as? Bool == true }
                    contentCheck = "task-content-preserved"
                    contentRestored = originalText && unrelatedAbsent
                    contentFacts = ["originalEditorVisibleCount": target.count, "originalEditorTextMatches": originalText,
                        "unrelatedEditorNotVisible": unrelatedAbsent, "nativeEditors": editors]
                } else {
                    let selected = screenshot.matches(restoredNodes)
                    contentCheck = "same-screenshot-bookmark-after-reenable"
                    contentRestored = selected
                    contentFacts = ["selectedTitle": screenshot.title, "expected": screenshot.heading, "selectedTitleRestored": selected]
                }
                return bookmarkRestored && contentRestored
            }
            // Native fields can restore before SwiftUI's lazy rows and filtered
            // results. Require the entire observable result within the same bound.
            _ = await waitUntil { observeRestoration() }
            try await image("lifecycle-" + page + "-restored")
            _ = observeRestoration()
            let diagnosticName = "lifecycle-" + page + "-restored-accessibility.json"
            let restoration: Facts = ["moduleID": id, "page": page, "bookmarkRestored": bookmarkRestored,
                "searchValue": search.isEmpty ? "not applicable" : restoredSearch ?? "unavailable",
                "contentCheck": contentCheck, "contentRestored": contentRestored,
                "content": contentFacts, "nodes": restoredNodes]
            try JSONSerialization.data(withJSONObject: restoration, options: [.prettyPrinted, .sortedKeys])
                .write(to: output.appendingPathComponent(diagnosticName), options: .atomic)
            try require("warehouse-content-and-bookmark-restored-" + id, bookmarkRestored, ["diagnostics": diagnosticName])
            try require(contentCheck, contentRestored, contentFacts.merging(["diagnostics": diagnosticName]) { _, new in new })
            if id == BuiltinCatalog.memo {
                try await action("notebook-resume-search", "explicitly-resume-saved-search") {
                    fieldValue(search) == "Lifecycle" && has("notebook-search-count")
                }
                try await image("lifecycle-notebook-search-resumed")
            }
            try require("all-module-payload-bytes-preserved-" + id,
                try userPayloads(in: session.support, files: files) == payloads
                    && modules.quickNotesVerificationState == originalNotes)
        }
        try require("lyrics-preferences-stay-out-of-library", !has("settings-nav-lyrics"),
            ["detail": "Only the current-song reader belongs in the library."])

        try await openModules("bundled-resources")
        try await revealControl("module-enabled-" + music, in: window)
        try require("music-has-switch-only", has("module-enabled-" + music) &&
            !has("module-actions-" + music) && !has("module-download-" + music) && !has("module-uninstall-" + music))
        let currentReceipts = try [music: receipt(music), screenshots: receipt(screenshots)]
        try require("switches-preserve-bundled-resources", currentReceipts == initialReceipts,
                    ["installedReceiptSHA256": currentReceipts])

        // Seed a user who removed the screenshot module in an older build.
        // Only this isolated legacy setup calls remove. Recovery must work
        // from the ordinary 24 switch, using the app's own sealed archive.
        try await action("module-enabled-" + screenshots, "disable-before-legacy-removal") {
            !enabled(screenshots) && host.hasSavedModuleState(screenshots, enabled: false)
        }
        await modules.tray.finishStopping()
        try await installation.remove(screenshots)
        let container = installation.root.appendingPathComponent("Installed/" + screenshots)
        let tombstone = installation.root.appendingPathComponent(screenshots + ".removed")
        let removed = !FileManager.default.fileExists(atPath: container.path)
        let tombstoneBytes = try Data(contentsOf: tombstone)
        let remainingPayloads = try userPayloads(in: session.support, files: files)
        try require("legacy-module-removed-and-data-kept",
            removed && tombstoneBytes == Data("removed\n".utf8) && remainingPayloads == payloads &&
                !installation.isInstalled(screenshots) && installation.hasBundledArchive(screenshots) &&
                !modules.tray.active && !modules.tray.connected && !enabled(screenshots),
            ["userPayloadSHA256": remainingPayloads, "installedContainerRemoved": removed])
        try await revealControl("module-enabled-" + screenshots, in: window)
        try require("legacy-removal-offers-single-switch", has("module-enabled-" + screenshots) &&
            !has("module-download-" + screenshots) && !has("module-uninstall-" + screenshots))
        try await image("lifecycle-legacy-removal")
        try await readDisabledArchive(screenshots, page: "screenshotArchive", stage: "legacy-removal")
        try await action("module-enabled-" + screenshots, "native-reenable-after-legacy-removal") {
            enabled(screenshots) && host.registry.states[screenshots] == .resident &&
                host.hasSavedModuleState(screenshots, enabled: true) && installation.isInstalled(screenshots)
        }
        let restored = await installation.permitsStart(screenshots)
        let restoredReceipt = try receipt(screenshots)
        try require("legacy-recovery-uses-bundled-resources", restored &&
            !FileManager.default.fileExists(atPath: tombstone.path) && window.attachedSheet == nil,
            ["installedReceiptSHA256": restoredReceipt])
        try await openArchive("screenshotArchive")
        let selected = await waitUntil {
            screenshot.matches(UnifiedWorkbenchAcceptance.nativeAccessibilityDiagnostics(in: window))
        }
        try await image("lifecycle-legacy-restored")
        try require("legacy-recovery-restores-original-data", try userPayloads(in: session.support, files: files) == payloads &&
            selected && modules.quickNotesVerificationState == originalNotes, ["expected": screenshot.heading])
        finished = true
        return Report(checks: checks, pictures: pictures)
    }

    private static func writingHistoryContainsFixture(_ id: String, in window: NSWindow) -> Bool {
        guard window.isVisible, let content = window.contentView else { return false }
        let original = id == BuiltinCatalog.memo ? "Lifecycle note — preserve this exact saved text."
            : "Lifecycle task — preserve completion and text."
        var stack: [NSView] = [content]
        while let view = stack.popLast() {
            stack.append(contentsOf: view.subviews)
            if let text = view as? NSTextView, text.accessibilityIdentifier() == "history-readonly-body",
               !text.isHiddenOrHasHiddenAncestor, !text.visibleRect.isEmpty, !text.isEditable, text.isSelectable,
               text.string.contains(original) { return true }
        }
        return false
    }

    static func waitUntil(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<40 {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return condition()
    }

    private static func userPayloads(in support: URL, files: URL) throws -> [String: String] {
        var values: [String: String] = [:]
        let notebook = support.appendingPathComponent("Nearpane/sidebar-notebook.json")
        values["Nearpane/sidebar-notebook.json"] = digest(try Data(contentsOf: notebook))
        for root in [files, support.appendingPathComponent("Riftlet"), support.appendingPathComponent("Nearpane/Lyrics")] {
            guard let contents = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey]) else { continue }
            for case let file as URL in contents {
                let properties = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                guard properties.isRegularFile == true, properties.isSymbolicLink != true,
                      file.path.hasPrefix(files.path + "/") || file.pathExtension == "png"
                        || (file.path.hasPrefix(support.path + "/Nearpane/Lyrics/") && file.pathExtension == "json") else { continue }
                values[String(file.path.dropFirst(support.path.count + 1))] = digest(try Data(contentsOf: file))
            }
        }
        return values
    }

    static func revealControl(_ id: String, in window: NSWindow) async throws {
        let roles: Set<String> = ["AXButton", "AXCheckBox", "AXSwitch", "AXPopUpButton", "AXMenuButton", "AXLink"]
        guard let content = window.contentView else { throw Failure("Missing module window content") }
        func locate() -> NSRect? {
            content.layoutSubtreeIfNeeded()
            // Show the whole card for a menu action. Query its group directly,
            // then verify both real controls and the menu in nativeModuleRow.
            if id.hasPrefix("module-open-") {
                let cardID = "module-card-" + id.dropFirst("module-open-".count)
                if let card = UnifiedWorkbenchAcceptance.nativeControlFrame(cardID, in: window, roles: ["AXGroup"]),
                   card.height < content.bounds.height { return card }
            }
            return UnifiedWorkbenchAcceptance.nativeControlFrame(id, in: window, roles: roles)
        }
        var pending = [content]
        var candidates: [NSScrollView] = []
        content.layoutSubtreeIfNeeded()
        while let view = pending.popLast() {
            if let scroll = view as? NSScrollView, scroll.bounds.width > content.bounds.width / 2,
               !scroll.isHiddenOrHasHiddenAncestor, scroll.alphaValue > 0,
               content.bounds.intersects(scroll.convert(scroll.visibleRect, to: content)) {
                candidates.append(scroll)
            }
            pending.append(contentsOf: view.subviews)
        }
        guard candidates.count == 1, let document = candidates[0].documentView else {
            guard await waitUntil({ locate().map { window.frame.contains($0) } == true }) else {
                throw Failure("The module control has no unique native content scroll area: " + id)
            }
            return
        }
        let scroll = candidates[0]
        // Lazy rows can appear, move and even be recycled after the first
        // scroll. Measure again after layout instead of trusting that frame.
        var previous: NSRect?
        var scan: CGFloat = 0
        var diagnostic = ""
        for _ in 0..<40 {
            let target = locate()
            let viewport = scroll.documentVisibleRect
            let end = max(0, document.bounds.height - viewport.height)
            let y: CGFloat
            if let target {
                let rect = document.convert(window.convertFromScreen(target), from: nil)
                diagnostic = "frame=\(target) rect=\(rect)"
                if window.frame.contains(target), viewport.contains(rect) {
                    if previous == target { return }
                    previous = target
                    try await Task.sleep(for: .milliseconds(50))
                    continue
                }
                // Keep a margin on both edges even at fractional scale.
                y = min(end, max(0, rect.midY - viewport.height / 2))
            } else {
                diagnostic = "no enabled control"
                // Materialize the next lazy row without guessing a button.
                y = min(scan, end)
                scan = y >= end ? 0 : y + max(1, viewport.height * 0.75)
            }
            previous = nil
            if viewport.minY != y {
                scroll.contentView.scroll(to: NSPoint(x: viewport.minX, y: y))
                scroll.reflectScrolledClipView(scroll.contentView)
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw Failure("Native module control not visible after scrolling: \(id) \(diagnostic) viewport=\(scroll.documentVisibleRect) bounds=\(document.bounds)")
    }

    @MainActor private struct ModuleRow {
        let frame: NSRect
        let menus: [(button: NSPopUpButton, frame: NSRect)]
        var diagnostic: Facts {
            ["moduleRowFound": true, "rowFrame": NSStringFromRect(frame), "menuCount": menus.count,
             "menus": menus.map { ["frame": NSStringFromRect($0.frame), "enabled": $0.button.isEnabled,
                                    "title": $0.button.title] as Facts }]
        }
    }

    /// SwiftUI Menu exposes its image identifier (ellipsis), not module-actions.
    /// Bind the real popup to the exact module's open button and toggle, using the
    /// smallest measured native row containing both and no other module opener.
    private static func nativeModuleRow(_ id: String, in window: NSWindow) -> ModuleRow? {
        guard window.isVisible, let content = window.contentView else { return nil }
        let identifiers = ["module-open-" + id, "module-enabled-" + id]
        // One complete hit-test pass establishes uniqueness and card membership
        // for both controls. Recheck the live, enabled targets before clicking.
        let nodes = UnifiedWorkbenchAcceptance.nativeSemanticFrames(in: window)
        func visibleFrame(_ identifier: String, roles: Set<String>) -> NSRect? {
            let matches = nodes.filter { $0.identifier == identifier }
            guard matches.count == 1, let node = matches.first, roles.contains(node.role),
                  let frame = node.frame, window.frame.contains(frame),
                  let live = UnifiedWorkbenchAcceptance.nativeControlFrame(identifier, in: window, roles: roles),
                  frame == live else { return nil }
            return frame
        }
        guard let opener = visibleFrame(identifiers[0], roles: ["AXButton"]),
              let toggle = visibleFrame(identifiers[1], roles: ["AXCheckBox", "AXSwitch"]) else { return nil }
        let cards = nodes.filter { $0.identifier == "module-card-" + id }.compactMap { $0.frame }
        let otherOpeners = nodes.compactMap { node -> NSRect? in
            node.identifier.hasPrefix("module-open-") && node.identifier != identifiers[0] ? node.frame : nil
        }
        var pending = [content]
        var views: [(view: NSView, frame: NSRect)] = []
        while let view = pending.popLast() {
            pending.append(contentsOf: view.subviews)
            guard view.window === window, !view.isHiddenOrHasHiddenAncestor,
                  view.visibleRect.intersects(view.bounds) else { continue }
            let frame = window.convertToScreen(view.convert(view.bounds, to: nil))
            guard frame.width > 1, frame.height > 1, frame.width.isFinite, frame.height.isFinite else { continue }
            views.append((view, frame))
        }
        // A SwiftUI grid tile need not have a dedicated NSView. Its semantic
        // group must still enclose both real controls and no adjacent opener.
        guard let row = (cards + views.map({ $0.frame })).filter({ frame in
            frame.contains(opener) && frame.contains(toggle)
                && !otherOpeners.contains { frame.contains(NSPoint(x: $0.midX, y: $0.midY)) }
        }).min(by: { $0.width * $0.height < $1.width * $1.height }) else { return nil }
        let menus = views.compactMap { item -> (button: NSPopUpButton, frame: NSRect)? in
            guard let button = item.view as? NSPopUpButton, window.frame.contains(item.frame),
                  row.contains(NSPoint(x: item.frame.midX, y: item.frame.midY)), item.frame.midX > row.midX,
                  !item.frame.intersects(opener), !item.frame.intersects(toggle),
                  // Entry location uses a separate AppKit pop-up in this same card.
                  button.accessibilityIdentifier() != "module-entry-" + id else { return nil }
            return (button, item.frame)
        }
        return ModuleRow(frame: row, menus: menus)
    }

    private static func clickNativeButton(_ identifier: String, in window: NSWindow, output: URL,
                                          expecting expected: () -> Bool) async throws -> Facts {
        let before = expected()
        let controls = UnifiedWorkbenchAcceptance.nativeControlObservations(identifier, named: [], roles: ["AXButton"], in: window)
        var evidence: Facts = ["identifier": identifier, "passed": false, "expectedBeforeAction": before,
            "method": "One AppKit mouse event pair at the unique visible native button", "directModelWrite": false,
            "controlMatches": controls, "nodesBefore": UnifiedWorkbenchAcceptance.nativeAccessibilityDiagnostics(in: window)]
        defer {
            evidence["nodesAfter"] = UnifiedWorkbenchAcceptance.nativeAccessibilityDiagnostics(in: window)
            if let data = try? JSONSerialization.data(withJSONObject: evidence, options: [.prettyPrinted, .sortedKeys]) {
                try? data.write(to: output.appendingPathComponent("lifecycle-click-" + identifier + ".json"), options: .atomic)
            }
        }
        guard !before, controls.count == 1, controls[0]["visible"] as? Bool == true,
              controls[0]["enabled"] as? Bool == true,
              let frame = UnifiedWorkbenchAcceptance.nativeControlFrame(identifier, in: window, roles: ["AXButton"]),
              window.frame.contains(frame) else { return evidence }
        let point = window.convertPoint(fromScreen: .init(x: frame.midX, y: frame.midY))
        var delivered = false
        let monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { event in
            MainActor.assumeIsolated {
                if event.window === window, frame.contains(window.convertPoint(toScreen: event.locationInWindow)) {
                    delivered = true
                }
            }
            return event
        }
        defer { if let monitor { NSEvent.removeMonitor(monitor) } }
        let events = [NSEvent.EventType.leftMouseDown, .leftMouseUp].compactMap { type in
            NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1)
        }
        guard events.count == 2 else { return evidence }
        for event in events { NSApp.postEvent(event, atStart: false) }
        let transitioned = await waitUntil { delivered && expected() }
        evidence["nativeMouseDownObserved"] = delivered
        evidence["observedExpectedResult"] = transitioned
        evidence["passed"] = delivered && transitioned
        return evidence
    }

    private static let searchPlaceholders = ["notebook-search": "搜索记事本",
        "tasks-search": "搜索待办",
        "screenshot-archive-search": "搜索截图"]

    /// Keep retained lazy-row objects in diagnostics, but distinguish them from
    /// actual visible editors using the native view's hidden state and clipping.
    private static func taskEditorObservations(in window: NSWindow) -> [Facts] {
        guard let content = window.contentView else { return [] }
        var pending = [content]
        var observations: [Facts] = []
        while let view = pending.popLast() {
            pending.append(contentsOf: view.subviews)
            guard let editor = view as? NSTextView, editor.window === window else { continue }
            let identifier = editor.accessibilityIdentifier()
            guard identifier.hasPrefix("task-board-editor-") else { continue }
            let frame = window.convertToScreen(editor.convert(editor.bounds, to: nil))
            let clipped = editor.visibleRect.intersection(editor.bounds)
            let visible = window.isVisible && !editor.isHiddenOrHasHiddenAncestor
                && clipped.width > 1 && clipped.height > 1 && window.frame.intersects(frame)
            observations.append(["identifier": identifier, "value": editor.string, "frame": NSStringFromRect(frame),
                "visibleRect": NSStringFromRect(clipped), "hidden": editor.isHiddenOrHasHiddenAncestor, "visible": visible])
        }
        return observations
    }

    /// Plain SwiftUI TextField can expose a real NSTextField / AXTextField with
    /// no accessibility identifier. Match its exact public placeholder instead;
    /// never select an arbitrary text field or write its backing SwiftUI state.
    static func nativeSearchField(_ identifier: String, in window: NSWindow) -> NSTextField? {
        guard let placeholder = searchPlaceholders[identifier], window.isVisible,
              let content = window.contentView else { return nil }
        var pending = [content]
        var matches: [NSTextField] = []
        while let view = pending.popLast() {
            pending.append(contentsOf: view.subviews)
            guard let field = view as? NSTextField, field.window === window,
                  field.isEnabled, field.isEditable, !field.isHiddenOrHasHiddenAncestor,
                  field.accessibilityIdentifier() == identifier || field.placeholderString == placeholder else { continue }
            let frame = window.convertToScreen(field.convert(field.bounds, to: nil))
            guard frame.origin.x.isFinite, frame.origin.y.isFinite, frame.width.isFinite, frame.height.isFinite,
                  frame.width > 1, frame.height > 1, window.frame.contains(frame),
                  field.visibleRect.intersects(field.bounds) else { continue }
            matches.append(field)
        }
        return matches.count == 1 ? matches[0] : nil
    }

    static func enterSearch(_ text: String, identifier: String, in window: NSWindow, output: URL, evidenceSuffix: String = "") async throws -> Bool {
        var evidence: Facts = ["identifier": identifier, "placeholder": searchPlaceholders[identifier] ?? "",
            "method": "Unique native NSTextField placeholder, AppKit mouse events and NSTextInputClient.insertText",
            "directModelWrite": false, "textReadback": false]
        defer {
            evidence["nodesAfter"] = UnifiedWorkbenchAcceptance.nativeAccessibilityDiagnostics(in: window)
            if let data = try? JSONSerialization.data(withJSONObject: evidence, options: [.prettyPrinted, .sortedKeys]) {
                try? data.write(to: output.appendingPathComponent("lifecycle-search-" + identifier + evidenceSuffix + ".json"), options: .atomic)
            }
        }
        guard let field = nativeSearchField(identifier, in: window) else { return false }
        let frame = window.convertToScreen(field.convert(field.bounds, to: nil))
        evidence["frame"] = NSStringFromRect(frame)
        evidence["observedPlaceholder"] = field.placeholderString ?? ""
        evidence["observedIdentifier"] = field.accessibilityIdentifier() ?? ""
        let point = window.convertPoint(fromScreen: NSPoint(x: frame.midX, y: frame.midY))
        var mouseDownObserved = false
        let monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { event in
            MainActor.assumeIsolated {
                if event.window === window && frame.contains(window.convertPoint(toScreen: event.locationInWindow)) {
                    mouseDownObserved = true
                }
            }
            return event
        }
        defer { if let monitor { NSEvent.removeMonitor(monitor) } }
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            if let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1) {
                NSApp.postEvent(event, atStart: false)
            }
        }
        let focused = await waitUntil {
            guard mouseDownObserved, let editor = window.firstResponder as? NSTextView else { return false }
            return editor.isFieldEditor && field.currentEditor() === editor
        }
        evidence["nativeMouseDownObserved"] = mouseDownObserved
        evidence["nativeFieldEditorFocused"] = focused
        guard focused, let editor = window.firstResponder as? NSTextView else { return false }
        editor.insertText(text, replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        let updated = await waitUntil {
            nativeSearchField(identifier, in: window) === field
                && (field.currentEditor()?.string ?? field.stringValue) == text
        }
        evidence["textReadback"] = updated
        evidence["observedValue"] = field.currentEditor()?.string ?? field.stringValue
        return updated
    }

    @MainActor private final class MenuProbe: NSObject {
        var active = false
        var menus: [NSMenu] = []
        var items: [Facts] = []
        var trackedActionSent = false
        var finished = false
        var orderObservations = 0
        @objc func opened(_ notification: Notification) {
            guard active, let menu = notification.object as? NSMenu, menu !== NSApp.mainMenu,
                  !menus.contains(where: { $0 === menu }) else { return }
            menus.append(menu)
        }
        @objc func acted(_ notification: Notification) {
            guard let item = notification.userInfo?["MenuItem"] as? NSMenuItem else { return }
            if menus.contains(where: { $0.items.contains(where: { $0 === item }) }) { trackedActionSent = true }
        }
    }

    /// Inspect the actual order menu without invoking any command.
    private static func exerciseModuleMenu(in window: NSWindow, id: String, output: URL,
                                           expectedOrderOnly: [String: Bool]) async throws -> Facts {
        var row: ModuleRow?
        _ = await waitUntil {
            row = nativeModuleRow(id, in: window)
            return row?.menus.count == 1 && row?.menus.first?.button.isEnabled == true
        }
        var evidence: Facts = (row?.diagnostic ?? ["moduleRowFound": false]).merging([
            "moduleID": id, "openerIdentifier": "module-open-" + id,
            "method": "One AppKit mouse event pair at the unique native popup in the measured module row",
            "passed": false, "constructedMenu": false, "directRemoveCall": false,
            "nodesBefore": UnifiedWorkbenchAcceptance.nativeAccessibilityDiagnostics(in: window)
        ]) { _, new in new }
        evidence["expectedOrderOnly"] = expectedOrderOnly
        defer {
            evidence["nodesAfter"] = UnifiedWorkbenchAcceptance.nativeAccessibilityDiagnostics(in: window)
            if let data = try? JSONSerialization.data(withJSONObject: evidence, options: [.prettyPrinted, .sortedKeys]) {
                let name = "lifecycle-builtin-order-menu-" + id + ".json"
                try? data.write(to: output.appendingPathComponent(name), options: .atomic)
            }
        }
        guard let row, row.menus.count == 1, let popup = row.menus.first, popup.button.isEnabled,
              window.attachedSheet == nil else { return evidence }
        let popupFrame = popup.frame
        let probe = MenuProbe()
        NotificationCenter.default.addObserver(probe, selector: #selector(MenuProbe.opened(_:)), name: NSMenu.didBeginTrackingNotification, object: nil)
        NotificationCenter.default.addObserver(probe, selector: #selector(MenuProbe.acted(_:)), name: NSMenu.didSendActionNotification, object: nil)
        let deadline = ProcessInfo.processInfo.systemUptime + 4
        let timer = Timer(timeInterval: 0.05, repeats: true) { _ in
            MainActor.assumeIsolated {
                guard !probe.finished else { return }
                probe.items = probe.menus.flatMap { $0.items.map { ["title": $0.title, "enabled": $0.isEnabled,
                    "hidden": $0.isHidden, "action": $0.action.map(NSStringFromSelector) ?? "",
                    "separator": $0.isSeparatorItem, "submenu": $0.submenu != nil] } }
                // A pull-down button may have a display-only first item
                // which is not part of the opened menu. Ignore only that
                // exact empty label or a non-action separator. Every real
                // item, including a hidden/disabled delete, is audited.
                let commands = probe.menus.flatMap { menu in
                    menu.items.enumerated().compactMap { index, item -> NSMenuItem? in
                        if item.isSeparatorItem { return nil }
                        if item.title.isEmpty, item.submenu == nil,
                           item.action == nil || (index == 0 && popup.button.pullsDown &&
                               menu === popup.button.menu && popup.button.title.isEmpty) { return nil }
                        return item
                    }
                }
                let matches = probe.menus.count == 1 &&
                    commands.count == expectedOrderOnly.count &&
                    Set(commands.map(\.title)) == Set(expectedOrderOnly.keys) &&
                    commands.allSatisfy { item in
                        !item.isHidden && item.submenu == nil &&
                            (!item.isEnabled || item.action != nil) &&
                            expectedOrderOnly[item.title] == item.isEnabled
                    }
                probe.orderObservations = matches ? probe.orderObservations + 1 : 0
                if probe.orderObservations >= 2 || ProcessInfo.processInfo.systemUptime >= deadline {
                    probe.finished = true
                    probe.menus.forEach { $0.cancelTrackingWithoutAnimation() }
                }
            }
        }
        RunLoop.main.add(timer, forMode: .default)
        RunLoop.main.add(timer, forMode: .eventTracking)
        defer {
            timer.invalidate()
            NotificationCenter.default.removeObserver(probe)
            probe.menus.forEach { $0.cancelTrackingWithoutAnimation() }
        }
        probe.active = true
        var delivered = false
        let monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { event in
            MainActor.assumeIsolated {
                if event.window === window, popupFrame.contains(window.convertPoint(toScreen: event.locationInWindow)) {
                    delivered = true
                }
            }
            return event
        }
        defer { if let monitor { NSEvent.removeMonitor(monitor) } }
        let point = window.convertPoint(fromScreen: NSPoint(x: popupFrame.midX, y: popupFrame.midY))
        let events = [NSEvent.EventType.leftMouseDown, .leftMouseUp].compactMap { type in
            NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1)
        }
        guard events.count == 2 else { return evidence }
        for event in events { NSApp.postEvent(event, atStart: false) }
        let inspected = await waitUntil { delivered && probe.finished }
        let passed = inspected && probe.orderObservations >= 2 &&
            !probe.trackedActionSent && window.attachedSheet == nil
        evidence["stableOrderMenuObservations"] = probe.orderObservations
        evidence["noMenuActionInvoked"] = !probe.trackedActionSent
        evidence.merge(["passed": passed, "nativeMouseDownObserved": delivered,
            "observedMenuItems": probe.items, "menuTrackingObserved": !probe.menus.isEmpty,
            "nativeMenuActionNotification": probe.trackedActionSent]) { _, new in new }
        return evidence
    }
}
#endif
