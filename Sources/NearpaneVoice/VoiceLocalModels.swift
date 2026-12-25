import Foundation
import Observation
import SaytileKit

/// Model weights are not recordings. Never open the standalone database or
/// overwrite the original installation when preparing a Nearpane model.
@MainActor @Observable
final class VoiceLocalModels {
    let owned: LocalASRService
    private let existing: LocalASRService?
    private let helpers: URL
    private let preference: UserDefaults
    private let requestDownload: @MainActor (LocalASRService, LocalASRID) async -> Void
    private let key = "voice.local.model"
    private(set) var current: LocalASRID?
    private(set) var checked = false
    var needsSetup: Bool { checked && current == nil }
    private(set) var available = Set<LocalASRID>()
    private(set) var preparing = false
    private(set) var failure: String?
    private var excluded = Set<LocalASRID>()
    private var revision = 0
    var requested: LocalASRID? {
        didSet {
            preference.set(requested?.rawValue, forKey: key)
            excluded.removeAll()
            revision += 1
        }
    }

    convenience init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        self.init(root: support.appending(path: "Nearpane Models/LocalModels"),
                  previous: support.appending(path: "Saytile Mandarin Candidate/LocalModels"),
                  helpers: Bundle.main.bundleURL.appending(path: "Contents/Helpers"))
    }

    init(root: URL, previous: URL?, helpers: URL, preference: UserDefaults = .standard,
         requestDownload: @escaping @MainActor (LocalASRService, LocalASRID) async -> Void = { service, id in
             let job = await service.library.download(id)
             await job?.value
         }) {
        self.helpers = helpers
        self.preference = preference
        self.requestDownload = requestDownload
        owned = LocalASRService(root: root, helpers: helpers)
        existing = previous.map { LocalASRService(root: $0, helpers: helpers) }
        requested = preference.string(forKey: key).flatMap(LocalASRID.init(rawValue:))
            .flatMap { LocalASRID.consumer.contains($0) ? $0 : nil }
    }

    private func hasRuntime(_ id: LocalASRID) -> Bool {
        if id == .apple { return true }
        let helper = helpers.appending(path: id.sherpaRuntime ? "SaytileSherpa" : "SaytileModelWorker")
        guard FileManager.default.isExecutableFile(atPath: helper.path) else { return false }
        if id == .qwen {
            let shader = helpers.deletingLastPathComponent().appending(path: "Resources/default.metallib")
            guard FileManager.default.isReadableFile(atPath: shader.path) else { return false }
        }
        return true
    }

    private func verified(_ id: LocalASRID) async -> LocalASRService? {
        guard hasRuntime(id) else { return nil }
        if await owned.availability(id).installed { return owned }
        if id != .apple, let existing, await existing.availability(id).installed { return existing }
        return nil
    }

    /// The model is resolved before opening capture and again on archive retry.
    /// A model failure may redirect the next utterance, never the current ticket.
    func resolve(inventory: Bool = false) async -> (LocalASRID, LocalASRService)? {
        let epoch = revision
        var visited = Set<LocalASRID>()
        var choices = [LocalASRID: LocalASRService]()
        let preferred = LocalModelRecommendation.preferred
        for id in [requested, preferred, .apple, .sherpa].compactMap({ $0 })
            where visited.insert(id).inserted && !excluded.contains(id) {
            if let service = await verified(id) {
                choices[id] = service
                if !inventory { break }
            }
        }
        guard !Task.isCancelled, epoch == revision else { return nil }
        if inventory { available = Set(choices.keys) }
        let id = LocalModelRecommendation.select(preferred: preferred, requested: requested,
            available: Set(choices.keys), unavailable: excluded)
        current = choices[id] == nil ? nil : id
        checked = true
        guard let service = choices[id] else { return nil }
        return (id, service)
    }

    func apply(to audio: AudioController, explicit: Bool = true) async throws {
        // A fresh user start/retry may recheck a transiently failed engine. The
        // automatic callback must never loop back to it for the same capture.
        if explicit, current == nil, !excluded.isEmpty {
            excluded.removeAll()
            revision += 1
        }
        guard let (id, service) = await resolve() else {
            throw AudioFailure.message("本机识别资源未就绪，请在语音设置中准备模型。")
        }
        audio.selectLocalModels(live: id, archive: id, service: service) { [weak self, weak audio] failed in
            Task { @MainActor in
                guard let self, let audio, self.current == failed else { return }
                self.excluded.insert(failed)
                self.revision += 1
                try? await self.apply(to: audio, explicit: false)
            }
        }
    }

    func prepare(_ id: LocalASRID) async {
        guard !preparing, id != .apple, LocalASRID.consumer.contains(id) else { return }
        preparing = true
        defer { preparing = false }
        failure = nil
        // Weights cannot replace a missing packaged engine or Metal library.
        // Don't spend hundreds of MB, then falsely call the same model ready.
        guard hasRuntime(id) else {
            failure = "当前安装缺少本机识别组件，请重新安装或更新 Nearpane。未下载模型。"
            _ = await resolve(inventory: true)
            return
        }
        if await verified(id) == nil { await requestDownload(owned, id) }
        let status = await owned.library.status(id)
        if await verified(id) == nil {
            failure = status.error ?? "本机识别仍未就绪，请检查安装或重试。"
        }
        excluded.remove(id)
        revision += 1
        _ = await resolve(inventory: true)
    }

    func release() async {
        revision += 1
        checked = false
        await owned.releaseIdle()
        await existing?.releaseIdle()
    }
}
