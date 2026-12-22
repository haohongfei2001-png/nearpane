import SwiftUI
import NearpaneCore

typealias AppleCardState<T> = State<T>

/// Presentation only. Apple reports membership and order; this cache remembers full-size rectangles.
struct AppleNativeStageCard: View {
    struct Measurement: Equatable {
        let frame: SurfaceRect
        let lifetime: UUID?
    }

    let group: AppleNativeStages.Group
    let snapshot: DesktopSnapshot
    let screen: DisplayObservation
    let width: CGFloat
    let pictureHeight, border, fontSize: CGFloat
    let rows: [DesktopWindowKey: WindowObservation]
    let badges: [DesktopWindowKey: WindowAppBadges.Badge]
    let gallery: DesktopWindowGallery?
    let permitted, interactive: Bool
    let currentNativeStripItem: Bool
    let lifetime: (DesktopWindowKey) -> UUID?
    let choose: (DesktopWindowKey?) -> Void
    var previewSize: CGSize? = nil
    var glass = PanelGlassSettings()
    @AppleCardState var retained: [DesktopWindowKey: Measurement] = [:]

    static func fullFrame(_ window: WindowObservation, currentStage: Bool, on display: DisplayObservation) -> SurfaceRect? {
        guard window.displayID == display.id, let m = window.metadata else { return nil }
        // A noncurrent Apple strip item can expose its compositor thumbnail as
        // CG geometry. Only a logical frame or the same retained incarnation
        // may position that member until its stage becomes current again.
        let catalogFrame = currentStage && m.hasCatalogGeometry == true ? m.globalFrame : nil
        let frame = m.catalogLogicalFrame ?? catalogFrame ??
            (currentStage && m.presentation == .confirmed && m.axStandardWindowNumber == m.number ? m.axFrame : nil)
        guard let frame, frame.geometry.isValid, frame.geometry.intersection(display.frame.geometry) != nil else { return nil }
        return frame
    }

    private func target(_ key: DesktopWindowKey) -> DesktopWindowTarget? {
        rows[key].flatMap {
            DesktopWindowTarget.preview($0, in: snapshot, now: snapshot.sampledTo, uptime: snapshot.native?.endedUptime ?? 0)
        }
    }

    static func layoutFrames(_ keys: [DesktopWindowKey], currentStage: Bool, screen: DisplayObservation,
                             rows: [DesktopWindowKey: WindowObservation], retained: [DesktopWindowKey: Measurement],
                             lifetime: (DesktopWindowKey) -> UUID?) -> [DesktopWindowKey: Measurement] {
        keys.reduce(into: [:]) { frames, key in
            let appearance = lifetime(key)
            if let row = rows[key], let frame = fullFrame(row, currentStage: currentStage, on: screen) {
                frames[key] = Measurement(frame: frame, lifetime: appearance)
            } else if let appearance, let previous = retained[key], previous.lifetime == appearance {
                frames[key] = previous
            }
        }
    }

    private func history(_ key: DesktopWindowKey) -> CGImage? {
        gallery?.nativeStageHistory(key, display: screen.id, snapshot: snapshot, permitted: permitted,
                                    nativeStripMember: currentNativeStripItem && group.evidence == .nativeStripItem)
    }

    var body: some View {
        let measured = Self.layoutFrames(group.members, currentStage: group.current, screen: screen, rows: rows,
                                         retained: retained, lifetime: lifetime)
        let size = previewSize ?? CGSize(width: width, height: (width - 16) * screen.frame.height / max(1, screen.frame.width) + 16)
        Group {
            if group.members.count == 1, let key = group.members.first {
                CurrentWindowCard(label: badges[key]?.name ?? "窗口", badge: badges[key], size: nil,
                    pictureLimit: CGSize(width: width, height: pictureHeight), target: target(key), key: key,
                    gallery: gallery, permitted: permitted, border: border, fontSize: fontSize, selected: { nil },
                    describe: { $0 }, select: { choose(nil) }, selectable: interactive, groupHistory: { history(key) },
                    spacePreview: SpacePreviewPresentation(displayFrame: screen.frame, windowFrame: measured[key]?.frame,
                        size: size, settings: glass, selected: group.current))
            } else {
                SpacePreviewCard(size: size, settings: glass, selected: group.current,
                                 hoverEnabled: interactive, selectBackground: interactive ? { choose(nil) } : nil) {
                    if measured.count == group.members.count {
                        layout(measured)
                    } else {
                        // Unknown native-strip rectangles must not become guessed document geometry.
                        HStack(spacing: 6) {
                            ForEach(group.members, id: \.self) { key in
                                member(key).frame(width: 24, height: 24)
                            }
                        }
                        .accessibilityValue("窗口位置尚未确认")
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("窗口组合")
                .accessibilityValue("\(group.members.count) 扇窗口")
            }
        }
        .accessibilityIdentifier("apple-stage:" + group.id)
        .onChange(of: measured, initial: true) { _, frames in
            if frames != retained { retained = frames }
        }
    }

    private func layout(_ measured: [DesktopWindowKey: Measurement]) -> some View {
        GeometryReader { proxy in
            let projection = SpacePreviewGeometry(contentFrames: measured.values.map(\.frame), size: proxy.size)
            ZStack(alignment: .topLeading) {
                Button { choose(nil) } label: { Color.clear.contentShape(Rectangle()) }
                    .buttonStyle(.plain).disabled(!interactive)
                    .accessibilityLabel("切换到此窗口组合")
                ForEach(group.members.reversed(), id: \.self) { key in
                    if let frame = measured[key]?.frame, let rect = projection.project(frame) {
                        member(key).frame(width: rect.width, height: rect.height)
                            .offset(x: rect.minX, y: rect.minY)
                    }
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
            .clipped()
        }
    }

    private func member(_ key: DesktopWindowKey) -> some View {
        let picture = target(key)
        return Button { choose(key) } label: {
            Group {
                if let picture {
                    WindowPanePicture(gallery: gallery, target: picture, permitted: permitted, icon: badges[key]?.icon,
                                      groupHistory: { history(key) }, showsHistoryBadge: false)
                } else if let last = history(key) {
                    Image(decorative: last, scale: 1).resizable().aspectRatio(contentMode: .fit)
                        .accessibilityValue("上次画面")
                } else {
                    (badges[key].map { Image(nsImage: $0.icon) } ?? Image(systemName: "macwindow"))
                        .resizable().scaledToFit().frame(maxWidth: 24, maxHeight: 24)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .modifier(SpaceWindowSurface())
        }
        .buttonStyle(.plain).disabled(!interactive)
        .modifier(GalleryCardExposure(gallery: gallery, target: picture))
        .accessibilityLabel(badges[key]?.name ?? "窗口")
        .accessibilityIdentifier("apple-stage-member:\(key.pid):\(key.number)")
    }
}
