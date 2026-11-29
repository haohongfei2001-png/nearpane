// Capture composition only: current production contents and surfaceCard material.
// Real 280 pt width, native content heights, no scaleEffect or opacity animation.
import AppKit
import SwiftUI
import NearpaneCore
import NearpaneTray
import LyricUI

@MainActor public struct FilmDualCards: View {
    let host: HostSession
    let modules: EmbeddedModules
    let showTray: Bool
    public init(host: HostSession, modules: EmbeddedModules, showTray: Bool) {
        self.host=host;self.modules=modules;self.showTray=showTray
    }
    public static func canonicalTrayHeight(rows: Int) -> CGFloat {
        CGFloat(LayoutComposer.compose(width:280,height:900,pinnedCount:0,expanded:false,
            settings:.init(),content:.toolsOnly,voiceEnabled:false,trayEnabled:true,
            trayRows:rows,lyricsHeight:0,toolOrder:[BuiltinCatalog.screenshots],spaceCount:0).screenshots.height)
    }
    public static func photographySize(lyricsHeight: Double, trayRows: Int, showTray: Bool) -> NSSize {
        let lyric=max(0,min(192,lyricsHeight))
        let tray=showTray ? Double(canonicalTrayHeight(rows:trayRows)) : 0
        return NSSize(width:280,height:lyric+tray+(lyric>0 && tray>0 ? 8:0))
    }
    private var order:[String] {
        host.registry.preferences.filter {
            $0.enabled && ($0.id == BuiltinCatalog.lyrics || (showTray && $0.id == BuiltinCatalog.screenshots))
        }.map(\.id)
    }
    public var body: some View {
        let size=Self.photographySize(lyricsHeight:modules.filmActualLyricsHeight,trayRows:modules.tray.rowCount,showTray:showTray)
        VStack(spacing:8) {
            ForEach(order,id:\.self) { id in
                if id == BuiltinCatalog.lyrics, let lyrics=modules.lyrics,lyrics.height>0 {
                    HostLyricsCard(lyrics:lyrics)
                        .surfaceCard(width:280,settings:.init(),moduleID:BuiltinCatalog.lyrics)
                        .frame(width:280,height:lyrics.height)
                } else if id == BuiltinCatalog.screenshots {
                    TraySurface(modules.tray,left:false,settings:.init())
                        .surfaceCard(width:280,settings:.init(),moduleID:BuiltinCatalog.screenshots)
                        .frame(width:280,height:Self.canonicalTrayHeight(rows:modules.tray.rowCount))
                        .accessibilityIdentifier("film-riftlet-card")
                }
            }
        }
        .frame(width:280,height:max(1,size.height),alignment:.top)
        .environment(\.colorScheme,.light)
        .nativeVerificationAccessibility()
    }
}

public extension EmbeddedModules {
    var filmActualLyricsModel: LyricAppModel? { lyrics?.module.model }
    var filmActualLyricsHeight: Double { lyrics?.height ?? 0 }
    func filmExposeRealSurfaces() { setInteractionHidden(false) }
}
