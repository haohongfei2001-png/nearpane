#if canImport(NearpaneLyricsModule)
import SwiftUI
import LyricUI
import NearpaneCore

/// A reversible entry into the same lyric session. It does not replace the
/// established 192pt lyric/hover panel or manufacture a second player model.
struct StowedLyricsCard: View {
    let lyrics: HostLyrics
    let horizontal: Bool
    let expand: () -> Void
    @ObservedObject private var model: LyricAppModel
    @State private var surfaceID = UUID()

    init(lyrics: HostLyrics, horizontal: Bool, expand: @escaping () -> Void) {
        self.lyrics = lyrics; self.horizontal = horizontal; self.expand = expand
        self.model = lyrics.module.model
    }

    private var playing: Bool { model.snapshot.state == .playing }
    private var mayToggle: Bool {
        model.ownsSession && !model.isPerformingCommand &&
            (playing ? model.snapshot.capabilities.canPause : model.snapshot.capabilities.canPlay)
    }

    var body: some View {
        let axis = horizontal ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: 8))
        axis {
            Button(action: expand) {
                let info = horizontal ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
                info {
                    Group {
                        if let artwork = model.artwork {
                            Image(nsImage: artwork).resizable().scaledToFill()
                        } else {
                            RoundedRectangle(cornerRadius: 5).fill(.primary.opacity(0.06))
                        }
                    }.frame(width: 30, height: 30).clipShape(RoundedRectangle(cornerRadius: 5))
                    VStack(alignment: horizontal ? .center : .leading, spacing: 2) {
                        Text(model.title).font(.system(size: 12, weight: .medium)).lineLimit(horizontal ? 2 : 1)
                        if !horizontal { Text(model.artist).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1) }
                    }
                    if !horizontal { Spacer(minLength: 0) }
                }.frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("展开歌词板")
                .accessibilityIdentifier("lyrics-expand")
            Button { model.togglePlayback() } label: {
                Image(systemName: playing ? "pause.fill" : "play.fill")
                    .font(.system(size: 13, weight: .medium)).frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(!mayToggle)
                .accessibilityLabel(playing ? "暂停" : "播放")
                .accessibilityIdentifier("lyrics-compact-playback")
        }
        .padding(.horizontal, horizontal ? 8 : 10).padding(.vertical, horizontal ? 12 : 4)
        .onAppear { lyrics.setMounted(true, surface: surfaceID) }
        .onDisappear { lyrics.setMounted(false, surface: surfaceID) }
        .accessibilityIdentifier("nearpane-lyrics-compact")
    }
}
#endif
