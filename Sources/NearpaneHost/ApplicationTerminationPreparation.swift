import Foundation
import Observation

/// A refusal ends one AppKit termination request, not the accepted disk or
/// restoration work. A late result cannot turn that refusal into permission to
/// quit; the Host keeps the preparation task until its safe cleanup completes.
@MainActor
final class ApplicationTerminationPreparation {
    enum Stage: String {
        case startup = "结束启动任务"
        case transfer = "完成资料复制"
        case notebook = "保存记事本和待办"
        case voiceDraft = "保存语音草稿"
        case update = "准备安装更新"
        case feedback = "保存反馈"
        case profile = "完成资料切换"
        case windows = "恢复窗口"
        case configuration = "保存设置"
        case modules = "完成截图和模块收尾"
        case desktop = "结束桌面观察"
    }

    struct Failure: Equatable {
        let stage: Stage
        let reason: String
        let timedOut: Bool
    }

    /// A panel can outlive the termination request. Keep the result of the
    /// accepted restore separate from AppKit's immutable refusal.
    @Observable @MainActor
    final class WindowResult {
        fileprivate enum State { case waiting, restored, blocked(String) }
        fileprivate var state = State.waiting

        func message(or refusal: String) -> String {
            switch state {
            case .waiting: return refusal
            case .restored: return "窗口已恢复。"
            case .blocked(let reason): return reason
            }
        }
    }

    let windowResult = WindowResult()
    private(set) var stage = Stage.notebook
    private(set) var failure: Failure?
    private(set) var committed = false
    private var deadline: Task<Void, Never>?
    private let requestIsCurrent: @MainActor () -> Bool
    private let refused: @MainActor (Failure) -> Void

    init(timeout: Duration = .seconds(15),
         requestIsCurrent: @escaping @MainActor () -> Bool = { true },
         refused: @escaping @MainActor (Failure) -> Void) {
        self.requestIsCurrent = requestIsCurrent
        self.refused = refused
        deadline = Task { [weak self] in
            do { try await Task.sleep(for: timeout) } catch { return }
            guard let self else { return }
            refuse(reason: "等待\(stage.rawValue)超时。当前任务会继续，完成后可重试。", timedOut: true)
        }
    }

    private func canProceed() -> Bool {
        guard failure == nil, !committed else { return false }
        guard requestIsCurrent() else {
            stage = .update
            refuse(reason: "更新状态已变化，已取消本次退出。你可以继续使用 Nearpane 或重新检查更新。")
            return false
        }
        return true
    }

    func check(_ stage: Stage, reason: @MainActor () -> String,
               operation: @MainActor () async -> Bool) async -> Bool {
        guard canProceed() else { return false }
        self.stage = stage
        let ready = await operation()
        guard canProceed() else { return false }
        if !ready { refuse(reason: reason()) }
        return ready
    }

    func checkWindows(reason: @MainActor () -> String,
                      operation: @MainActor () async -> Bool) async -> Bool {
        var issue = ""
        return await check(.windows, reason: { issue }) {
            let restored = await operation()
            // A late completion only refreshes the message. The enclosing
            // check still refuses to advance an expired request.
            if restored {
                windowResult.state = .restored
            } else {
                issue = reason()
                windowResult.state = .blocked(issue)
            }
            return restored
        }
    }

    func refuse(reason: String, timedOut: Bool = false) {
        guard failure == nil, !committed else { return }
        let failure = Failure(stage: stage, reason: reason, timedOut: timedOut)
        self.failure = failure
        deadline?.cancel()
        deadline = nil
        refused(failure)
    }

    func commit(finalCheck: @MainActor () -> Failure? = { nil }) -> Bool {
        guard canProceed() else { return false }
        // The final owner check and commit share one main-actor turn; nothing
        // can be admitted between observing the current writers and committing.
        if let block = finalCheck() {
            stage = block.stage
            refuse(reason: block.reason, timedOut: block.timedOut)
            return false
        }
        committed = true
        deadline?.cancel()
        deadline = nil
        return true
    }
}
