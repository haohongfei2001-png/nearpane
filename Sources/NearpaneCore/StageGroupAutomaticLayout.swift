import Foundation

public enum StageApplicationLayoutRule: String, Codable, CaseIterable, Sendable {
    case automatic, naturalSize, centered
}

/// Read from the retained original AX window only when a group's membership needs
/// a first layout. Ordinary group switching does not poll sizing attributes.
public struct StageWindowLayoutConstraint: Equatable, Sendable {
    public let canResize: Bool
    public let preservesNaturalSize: Bool
    public let minimumWidth, minimumHeight: Double
    public let preferredSize: SurfaceRect?

    public init(canResize: Bool, preservesNaturalSize: Bool = false, minimumWidth: Double = 1, minimumHeight: Double = 1,
                preferredSize: SurfaceRect? = nil) {
        self.canResize = canResize; self.preservesNaturalSize = preservesNaturalSize
        self.minimumWidth = minimumWidth; self.minimumHeight = minimumHeight
        self.preferredSize = preferredSize
    }
}

public struct StageGroupLayoutContext: Sendable {
    /// Actual usable area after the selected sidebar edge's persistent reservation.
    public let area: SurfaceRect
    public let windows: [NativeSpaceWindow: StageWindowLayoutConstraint]
    public init(area: SurfaceRect, windows: [NativeSpaceWindow: StageWindowLayoutConstraint]) {
        self.area = area; self.windows = windows
    }
}

public enum StageGroupAutomaticLayout {
    /// Returns relative layouts in the same basis used by the visibility ledger.
    /// Nil means sizing is temporarily incomplete, so switching can proceed and a
    /// later explicit selection can retry. An empty plan preserves natural sizes.
    public static func frames(for members: [StageGroupDirectory.Member], in workArea: SurfaceRect,
                              context: StageGroupLayoutContext) -> [UUID: SurfaceRect]? {
        let area = context.area.integralInterior
        guard workArea.geometry.isValid, area.geometry.isValid,
              workArea.geometry.intersection(area.geometry) == area.geometry,
              members.allSatisfy({ context.windows[$0.windowHint] != nil }) else { return nil }
        var result = [UUID: SurfaceRect]()
        for member in members {
            guard let rule = context.windows[member.windowHint], rule.canResize, let size = rule.preferredSize,
                  size.width.isFinite, size.height.isFinite, rule.minimumWidth.isFinite, rule.minimumHeight.isFinite else { continue }
            let width = max(size.width, rule.minimumWidth).rounded(.up), height = max(size.height, rule.minimumHeight).rounded(.up)
            guard width > 0, height > 0, width <= area.width, height <= area.height else { continue }
            let frame = SurfaceRect(x: (area.x + (area.width - width) / 2).rounded(),
                                    y: (area.y + (area.height - height) / 2).rounded(), width: width, height: height)
            result[member.id] = StageGroupWindow.relativeFrame(frame, in: workArea)
        }
        let tiled = members.filter {
            guard let rule = context.windows[$0.windowHint] else { return false }
            return rule.canResize && !rule.preservesNaturalSize && rule.preferredSize == nil
        }
        guard !tiled.isEmpty else { return result }
        var layout = ManagedWindowTiler(workspace: nil)
        do {
            for member in tiled {
                guard let rule = context.windows[member.windowHint] else { return nil }
                let key = member.windowHint
                let item = ManagedMember(.init(pid: key.pid, launch: key.birth, number: key.number, element: member.id),
                    minimumWidth: rule.minimumWidth, minimumHeight: rule.minimumHeight, canResize: true)
                layout = try layout.adding(item, in: area)
            }
            let frames = try Dictionary(uniqueKeysWithValues: layout.frames(in: area, wholePoints: true).map { id, frame in
                guard let relative = StageGroupWindow.relativeFrame(frame, in: workArea) else { throw WorkspaceFailure.invalidLayout }
                return (id.element, relative)
            })
            result.merge(frames) { _, new in new }
            return result
        } catch {
            // Minimum sizes can make a template impossible. Keep all real windows
            // usable at their existing sizes instead of failing the group switch.
            return result
        }
    }
}
