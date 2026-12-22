import Foundation

/// Surface coordinates are top-left logical points. Screen placement alone uses AppKit coordinates.
public struct SurfaceRect: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double = 0, y: Double = 0, width: Double, height: Double) {
        self.x = x; self.y = y; self.width = width; self.height = height
    }
}

public enum SurfaceEdge: String, Codable, CaseIterable, Sendable {
    case left, right, top, bottom
    public var isHorizontal: Bool { self == .top || self == .bottom }
}

public struct ScreenGeometry: Equatable, Sendable {
    public let id: String
    public let frame: SurfaceRect
    public let visibleFrame: SurfaceRect

    /// Presentation generation evidence. Layout continues to use the logical-point rectangles.
    public let rotationDegrees: Double
    public let backingScale: Double

    public init(id: String, frame: SurfaceRect, visibleFrame: SurfaceRect, rotationDegrees: Double = 0, backingScale: Double = 1) {
        self.id = id; self.frame = frame; self.visibleFrame = visibleFrame
        self.rotationDegrees = rotationDegrees; self.backingScale = backingScale
    }
}

public enum SurfacePlacement {
    /// A missing preferred display falls back without rewriting the preference.
    public static func resolve(screens: [ScreenGeometry], preferredID: String?, edge: SurfaceEdge, settings: [String: DisplaySettings] = [:]) -> SurfaceRect? {
        let usable = screens.filter {
            [$0.frame, $0.visibleFrame].allSatisfy { rect in
                rect.x.isFinite && rect.y.isFinite && rect.width.isFinite && rect.width > 0 &&
                rect.height.isFinite && rect.height > 0
            }
        }
        guard let screen = usable.first(where: { $0.id == preferredID }) ?? usable.first else { return nil }
        return (settings[screen.id] ?? .init()).panel(on:screen,fallbackEdge:edge)
    }
}

public struct SurfaceLayout: Equatable, Sendable {
    public let voice: SurfaceRect
    public let screenshots: SurfaceRect
    public let additionalTools: [String: SurfaceRect]
    public let desktop: SurfaceRect
    public let moduleRail: SurfaceRect?
    public let expanded: SurfaceRect?
    public let railCapacity: Int
    public let overflowCount: Int
    /// These describe the presentation only; pressure never writes saved geometry.
    public let isHorizontal: Bool
    public let collapsedTools: Set<String>
    public let spaceCardSize: SurfaceRect
    public let contentWidth: Double
    public let contentHeight: Double
    public var buttonBoard: SurfaceRect? = nil
    public var overflowBoard: SurfaceRect? = nil

    public var windowArea: SurfaceRect {
        guard let moduleRail else { return desktop }
        if isHorizontal {
            return .init(x: desktop.x + moduleRail.width, y: desktop.y,
                         width: max(0, desktop.width - moduleRail.width), height: desktop.height)
        }
        return .init(x: desktop.x, y: desktop.y + moduleRail.height, width: desktop.width,
                     height: max(0, desktop.height - moduleRail.height))
    }

    public func frame(for moduleID: String) -> SurfaceRect? {
        switch moduleID {
        case BuiltinCatalog.voice: voice.width > 0 && voice.height > 0 ? voice : nil
        case BuiltinCatalog.screenshots: screenshots.width > 0 && screenshots.height > 0 ? screenshots : nil
        case BuiltinCatalog.desktop: windowArea.width > 0 && windowArea.height > 0 ? windowArea : nil
        default: additionalTools[moduleID]
        }
    }

    /// Preserve the domain frames while accounting for the outer button-board surface.
    public func withContentExtent(width: Double, height: Double) -> Self {
        Self(voice: voice, screenshots: screenshots, additionalTools: additionalTools,
             desktop: desktop, moduleRail: moduleRail, expanded: expanded,
             railCapacity: railCapacity, overflowCount: overflowCount,
             isHorizontal: isHorizontal, collapsedTools: collapsedTools, spaceCardSize: spaceCardSize,
             contentWidth: width.isFinite ? max(0, width) : 0,
             contentHeight: height.isFinite ? max(0, height) : 0,
             buttonBoard: buttonBoard, overflowBoard: overflowBoard)
    }

    public func withButtonBoards(buttonBoard: SurfaceRect?, overflowBoard: SurfaceRect?) -> Self {
        var next = self
        next.buttonBoard = buttonBoard
        next.overflowBoard = overflowBoard
        return next
    }

    func withAdditionalTool(_ moduleID: String, frame: SurfaceRect) -> Self {
        var tools = additionalTools
        tools[moduleID] = frame
        return Self(voice: voice, screenshots: screenshots, additionalTools: tools,
                    desktop: desktop, moduleRail: moduleRail, expanded: expanded,
                    railCapacity: railCapacity, overflowCount: overflowCount,
                    isHorizontal: isHorizontal, collapsedTools: collapsedTools, spaceCardSize: spaceCardSize,
                    contentWidth: contentWidth, contentHeight: contentHeight,
                    buttonBoard: buttonBoard, overflowBoard: overflowBoard)
    }

    /// Keep the native glass mask aligned if a physically tiny surface must scroll.
    public func translated(x: Double = 0, y: Double = 0) -> Self {
        func shift(_ rect: SurfaceRect) -> SurfaceRect {
            .init(x: rect.x + x, y: rect.y + y, width: rect.width, height: rect.height)
        }
        return Self(voice: shift(voice), screenshots: shift(screenshots),
                    additionalTools: additionalTools.mapValues(shift), desktop: shift(desktop),
                    moduleRail: moduleRail.map(shift), expanded: expanded.map(shift),
                    railCapacity: railCapacity, overflowCount: overflowCount,
                    isHorizontal: isHorizontal, collapsedTools: collapsedTools, spaceCardSize: spaceCardSize,
                    contentWidth: contentWidth, contentHeight: contentHeight,
                    buttonBoard: buttonBoard.map(shift), overflowBoard: overflowBoard.map(shift))
    }
}

public enum LayoutComposer {
    public static func compose(width: Double, height: Double, pinnedCount: Int, expanded: Bool,
                               settings: DisplaySettings = .init(), content: PanelContent = .full,
                               voiceEnabled: Bool = true, trayEnabled: Bool = true, referenceHeight: Double? = nil,
                               voiceCompact: Bool = false, trayRows: Int = 0, trayFeedbackHeight: Double = 0, fileRows: Int = 0, fileFeedbackHeight: Double = 0,
                               lyricsHeight: Double = 0, notesHeight: Double = 128,
                               notesMinimumHeight: Double = 80, voiceMinimumHeight: Double = 80,
                               captureControlsHeight: Double = 0, trayImageCount: Int? = nil,
                               toolOrder: [String] = [BuiltinCatalog.voice, BuiltinCatalog.screenshots],
                               edge: SurfaceEdge? = nil, spaceCount: Int = 1,
                               displayAspectRatio: Double = 16.0 / 9.0, usage: SidebarUsageState = .init()) -> SurfaceLayout {
        let w = width.isFinite ? max(0, width) : 0
        let h = height.isFinite ? max(0, height) : 0
        let selectedEdge = edge ?? settings.edge ?? .right
        let horizontal = selectedEdge.isHorizontal
        let thickness = horizontal ? h : w
        let available = horizontal ? w : h
        let feedbackHeight = trayFeedbackHeight.isFinite ? max(0, trayFeedbackHeight) : 0
        let captureControls = captureControlsHeight.isFinite ? max(0, captureControlsHeight) : 0
        // The direct camera-cell surface is still used by standalone module
        // consumers. The dual surface explicitly supplies an image count and
        // reserves its capture header separately, including an empty warehouse.
        let imageOnly = trayImageCount != nil
        let emptyTrayHeight = imageOnly ? 0 : WorkbenchVisualPolicy.emptyTrayHeight
        let trayHeight = captureControls + (trayRows <= 0 ? emptyTrayHeight : (trayRows > 1 ? 144 : 76)) + feedbackHeight
        let hasTools = [.full, .compact, .toolsOnly, .voiceOnly, .trayOnly].contains(content)
        let hasAuxiliaryTools = content == .full || content == .toolsOnly
        let hasWindows = (content == .full || content == .spacesOnly) && spaceCount > 0
        let card = WorkbenchVisualPolicy.spaceCardSize(thickness: thickness,
            displayAspectRatio: displayAspectRatio, horizontal: horizontal)
        let cardLength = horizontal ? card.width : card.height
        let count = max(0, min(100_000, spaceCount))
        let desiredSpaces = hasWindows ? Double(count) * cardLength + Double(max(0, count - 1)) * WorkbenchVisualPolicy.moduleGap : 0
        // Unshipped legacy sample adapters retain access without entering the
        // shipped voice/tray/lyrics/notes sequence or stealing thumbnail size.
        let railLength = pinnedCount > 0 && content != .hidden ? 32.0 : 0
        let sampleOnlyID = "nearpane.legacy-module-strip"
        var order = toolOrder
        if hasWindows && !order.contains(BuiltinCatalog.desktop) { order.append(BuiltinCatalog.desktop) }
        if !hasWindows && railLength > 0 { order.append(sampleOnlyID) }
        var seen = Set<String>()
        var ids: [String] = []
        let voiceMinimum = voiceMinimumHeight.isFinite ? min(144, max(80, voiceMinimumHeight)) : 80
        let notesMinimum = notesMinimumHeight.isFinite ? min(280, max(80, notesMinimumHeight)) : 80
        var lengths: [String: Double] = [:]
        for id in order where seen.insert(id).inserted {
            let length: Double
            switch id {
            case BuiltinCatalog.desktop where hasWindows: length = desiredSpaces + railLength
            case sampleOnlyID: length = railLength
            case BuiltinCatalog.voice where hasTools && voiceEnabled && content != .trayOnly:
                length = horizontal
                    ? (voiceCompact && !usage.voiceInUse ? WorkbenchVisualPolicy.horizontalPausedVoiceWidth : WorkbenchVisualPolicy.horizontalVoiceWidth)
                    : 144
            case BuiltinCatalog.screenshots where hasTools && trayEnabled && content != .voiceOnly:
                length = horizontal ? WorkbenchVisualPolicy.horizontalScreenshotWidth : trayHeight
            case BuiltinCatalog.tasks where hasAuxiliaryTools: length = horizontal ? 224 : 160
            case BuiltinCatalog.lyrics where hasAuxiliaryTools:
                if lyricsHeight.isFinite && lyricsHeight > 0 {
                    length = horizontal ? 224 : min(192, lyricsHeight)
                } else { length = 0 }
            case BuiltinCatalog.memo where hasAuxiliaryTools:
                length = notesHeight.isFinite
                    ? (horizontal ? WorkbenchVisualPolicy.horizontalNotesWidth(intrinsicHeight: notesHeight) : max(notesMinimum, min(280, notesHeight))) : 0
            case BuiltinCatalog.clock where hasAuxiliaryTools: length = horizontal ? 80 : 32
            default: continue
            }
            guard length > 0 else { continue }
            ids.append(id); lengths[id] = length
        }
        func gap(_ before: String, _ after: String) -> Double {
            // A reordered Spaces section keeps its breathing room on either side.
            before == BuiltinCatalog.desktop || after == BuiltinCatalog.desktop
                ? WorkbenchVisualPolicy.spacesSeparation : WorkbenchVisualPolicy.moduleGap
        }
        let gaps = zip(ids, ids.dropFirst()).reduce(0.0) { $0 + gap($1.0, $1.1) }
        func total() -> Double { lengths.values.reduce(0, +) + gaps }
        func reduce(_ id: String, to minimum: Double) {
            guard let old = lengths[id], old > minimum, total() > available else { return }
            lengths[id] = max(minimum, old - (total() - available))
        }
        if horizontal && !hasWindows && total() > available {
            // A few excess points must not clip the final tool when the text
            // panels can comfortably yield them. Without Spaces, preserve all
            // full controls; scroll the natural content only after these reading
            // widths are exhausted, instead of stowing otherwise usable tools.
            reduce(BuiltinCatalog.voice, to: WorkbenchVisualPolicy.horizontalPausedVoiceWidth)
            reduce(BuiltinCatalog.memo, to: 160)
            reduce(BuiltinCatalog.tasks, to: 160)
        }
        if hasWindows {
            func collapse(_ id: String, to minimum: Double) {
                // Capacity priorities apply to boards sharing the same surface.
                // One selected domain keeps its natural content extent; the outer
                // viewport can scroll without compacting that sole working board.
                guard ids.count > 1, let old = lengths[id], old > minimum, total() > available else { return }
                // Compact states are discrete. Never shave arbitrary points from a
                // line, button or content cell merely to make the arithmetic fit.
                lengths[id] = minimum
            }
            let compactTray = horizontal ? WorkbenchVisualPolicy.horizontalScreenshotWidth
                : min(trayHeight, captureControls + (trayRows > 0 ? 76 : emptyTrayHeight) + feedbackHeight)
            func compactLength(_ id: String) -> Double? {
                switch id {
                case BuiltinCatalog.voice: horizontal ? WorkbenchVisualPolicy.horizontalPausedVoiceWidth : voiceMinimum
                case BuiltinCatalog.memo: horizontal ? 160 : notesMinimum
                case BuiltinCatalog.screenshots: compactTray
                case BuiltinCatalog.tasks: horizontal ? 160 : 88
                // Mature lyrics and clock have no smaller state that retains all
                // controls and complete lines. Outer scrolling preserves them.
                default: nil
                }
            }
            let compactable = [BuiltinCatalog.voice, BuiltinCatalog.memo, BuiltinCatalog.tasks,
                               BuiltinCatalog.screenshots]
            // Allocation priority never changes the user's chosen display order.
            for id in compactable where usage.priority(of: id) == 5 {
                if let minimum = compactLength(id) { collapse(id, to: minimum) }
            }
            func fitSpacesViewport() {
                guard hasWindows, total() > available else { return }
                let tools = lengths.filter { $0.key != BuiltinCatalog.desktop }.values.reduce(0, +)
                let viewport = max(min(cardLength, available), available - tools - gaps - railLength)
                lengths[BuiltinCatalog.desktop] = min(desiredSpaces, viewport) + railLength
            }
            fitSpacesViewport()
            // Only after idle boards and the Spaces viewport yield do current
            // tools close optional content; a populated tray yields after those.
            for priority in [3, 2] {
                for id in compactable where usage.priority(of: id) == priority {
                    if let minimum = compactLength(id) { collapse(id, to: minimum) }
                }
            }
            // An active voice board is never compacted. If the smallest usable
            // states still exceed the physical screen, the existing outer scroll
            // keeps every control accessible at its normal size.
        }
        var position = 0.0
        var frames: [String: SurfaceRect] = [:]
        for (index, id) in ids.enumerated() {
            let length = lengths[id] ?? 0
            // The warehouse's latest end must end before its historical rows.
            // Giving it the horizontal bar's full thickness exposes expired
            // images below a compact entry row without any user scrolling.
            let screenshotAvailable = max(0, h - feedbackHeight - captureControls)
            let screenshotHeight = trayImageCount.map {
                WorkbenchVisualPolicy.horizontalScreenshotHeight(images: $0, available: screenshotAvailable)
            } ?? WorkbenchVisualPolicy.horizontalScreenshotHeight(rows: trayRows, available: screenshotAvailable)
            let cardHeight = horizontal && id == BuiltinCatalog.screenshots
                ? min(h, screenshotHeight + feedbackHeight + captureControls) : h
            frames[id] = horizontal
                ? .init(x: position, y: selectedEdge == .bottom ? h - cardHeight : 0,
                        width: length, height: cardHeight)
                : .init(y: position, width: w, height: length)
            position += length
            if index + 1 < ids.count { position += gap(id, ids[index + 1]) }
        }
        let empty = SurfaceRect(width: horizontal ? 0 : w, height: horizontal ? h : 0)
        let desktop = frames.removeValue(forKey: BuiltinCatalog.desktop) ?? frames.removeValue(forKey: sampleOnlyID) ?? empty
        let rail = min(railLength, horizontal ? desktop.width : desktop.height)
        let railRect: SurfaceRect? = rail > 0 ? (horizontal
            ? .init(x: desktop.x, width: rail, height: h)
            : .init(y: desktop.y, width: w, height: rail)) : nil
        let capacity = max(1, Int(max(0, thickness - 16) / max(1, settings.points(.railButtonWidth, in: thickness) + 4)))
        let expandedRect: SurfaceRect? = expanded ? .init(x: desktop.x + (horizontal ? rail : 0) + 6,
            y: desktop.y + (horizontal ? 0 : rail) + 6,
            width: max(0, desktop.width - (horizontal ? rail : 0) - 12),
            height: max(0, desktop.height - (horizontal ? 0 : rail) - 12)) : nil
        return SurfaceLayout(voice: frames.removeValue(forKey: BuiltinCatalog.voice) ?? empty,
            screenshots: frames.removeValue(forKey: BuiltinCatalog.screenshots) ?? empty, additionalTools: frames,
            desktop: desktop, moduleRail: railRect, expanded: expandedRect,
            railCapacity: capacity, overflowCount: max(0, pinnedCount - capacity), isHorizontal: horizontal,
            collapsedTools: [], spaceCardSize: card,
            contentWidth: horizontal ? position : w, contentHeight: horizontal ? h : position)
    }

    static func minimumToolHeight(_ id: String, preferred: Double, width: Double,
                                  settings: DisplaySettings, voiceCompact: Bool) -> Double {
        min(preferred, id == BuiltinCatalog.voice ? 80
            : id == BuiltinCatalog.memo ? 80 : id == BuiltinCatalog.screenshots ? 76 : preferred)
    }
}
