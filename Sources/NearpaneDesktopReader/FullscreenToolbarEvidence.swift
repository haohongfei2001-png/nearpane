import Foundation
import NearpaneCore

/// Maps the reader's twice-equal AXToolbar relationships to unique, stable CG
/// surfaces. It never changes window matching, membership or AX action identity.
enum FullscreenToolbarEvidence {
    static func matchingReads(_ first: [UUID: [AXFullscreenToolbar]], _ second: [UUID: [AXFullscreenToolbar]]) -> [UUID: [AXFullscreenToolbar]] {
        second.filter { first[$0.key] == $0.value }
    }

    static func owners(in windows: [WindowObservation], toolbars: [UUID: [AXFullscreenToolbar]]) -> [UInt32: ManagedWindowID] {
        var result = [UInt32: ManagedWindowID]()
        var ambiguous = Set<UInt32>()
        for parent in windows {
            guard let m = parent.metadata, let element = m.element, let launch = m.launchMicroseconds, launch > 0,
                  m.pid > 0, m.fullScreen == true, m.minimized == false, m.presentation == .confirmed,
                  m.axStandardWindowNumber == m.number,
                  parent.confidence == .geometryOnly || parent.confidence == .corroboratedMetadata,
                  let related = toolbars[element] else { continue }
            let identity = ManagedWindowID(pid: m.pid, launch: launch, number: m.number, element: element)
            for toolbar in related {
                // Two AX toolbars or CG windows with the same rectangle are not
                // a unique rendering relationship, even within one process.
                guard related.filter({ $0.frame == toolbar.frame }).count == 1 else { continue }
                let matches = windows.filter {
                    $0.metadata?.pid == m.pid && $0.metadata?.launchMicroseconds == launch &&
                    $0.metadata?.globalFrame.geometry == toolbar.frame
                }
                guard matches.count == 1, let surface = matches.first, let s = surface.metadata,
                      surface.displayID == parent.displayID, surface.confidence == .unknown,
                      s.number != m.number, s.element == nil, s.axFrame == nil, s.axStandardWindowNumber == nil,
                      s.minimized == nil, s.fullScreen == nil, s.isOnscreen == true, s.onActiveDesktop == true,
                      s.globalFrame != m.globalFrame,
                      m.globalFrame.geometry.intersection(toolbar.frame) == toolbar.frame else { continue }
                if result[s.number] != nil { ambiguous.insert(s.number) }
                else { result[s.number] = identity }
            }
        }
        for number in ambiguous { result.removeValue(forKey: number) }
        return result
    }
}
