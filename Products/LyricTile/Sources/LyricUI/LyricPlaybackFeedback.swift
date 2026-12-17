import Foundation
import LyricCore
import LyricPlayback

/// A concise result fits the existing secondary line. Its full explanation is
/// available to VoiceOver and the native help tag without adding another panel.
public struct LyricPlaybackFeedback: Equatable, Sendable {
    public let id = UUID()
    public let selection: LyricDomain.Selection
    public let summary: String
    public let detail: String

    init(error: any Error, selection: LyricDomain.Selection) {
        self.selection = selection
        detail = error.localizedDescription
        switch error as? PlaybackError {
        case .authorizationDenied?: summary = LyricLocalization.text("需要播放器授权", "Player access needed")
        case .playerExited?: summary = LyricLocalization.text("播放器已退出", "The player has quit")
        case .selectionChanged?: summary = LyricLocalization.text("歌曲已改变，请重试", "Track changed; try again")
        case .unsupported?: summary = LyricLocalization.text("此操作暂不可用", "Control unavailable")
        case .ambiguousSession?: summary = LyricLocalization.text("无法确认控制目标", "Control target unclear")
        case .sourceNotCurrent?: summary = LyricLocalization.text("播放来源已改变", "Playback source changed")
        case .commandInProgress?: summary = LyricLocalization.text("上一操作尚未完成", "Previous action pending")
        case .timeout?: summary = LyricLocalization.text("播放器未响应", "Player not responding")
        case .notConfirmed?: summary = LyricLocalization.text("操作结果未确认", "Result not confirmed")
        default: summary = LyricLocalization.text("暂时无法控制播放器", "Player control unavailable")
        }
    }
}
