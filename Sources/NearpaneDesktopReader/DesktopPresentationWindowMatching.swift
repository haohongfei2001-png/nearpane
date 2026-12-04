import WindowGeometryCore

/// Read-only fullscreen presentation can follow a positively numbered live
/// window while its CG and AX titles update independently. This fallback is
/// used only by the reader without experimental Space inventory: its output
/// has no Space membership or action grants. The shared WindowMatcher,
/// TargetResolver and the action helper's independent witnesses stay unchanged.
enum DesktopPresentationWindowMatching {
    static func matches(cg: [CGWindowMetadata], ax: [AXWindowMetadata]) -> [WindowMatch] {
        var matches = WindowMatcher.matches(cg: cg, ax: ax)
        guard matches.contains(where: { $0.confidence == .unknown }) else { return matches }

        // Reuse all process-birth, geometry and bipartite uniqueness checks.
        // Only exact positive AX window numbers may bypass a changing title;
        // an unnumbered geometry-only candidate cannot acquire that authority.
        let numbered = WindowMatcher.matches(cg: cg.map {
            CGWindowMetadata(process: $0.process, windowID: $0.windowID, title: nil,
                frame: $0.frame, layer: $0.layer, isOnscreen: $0.isOnscreen,
                frontToBackIndex: $0.frontToBackIndex)
        }, ax: ax.map {
            AXWindowMetadata(process: $0.process, elementToken: $0.elementToken,
                identifier: $0.identifier, title: nil, role: $0.role, subrole: $0.subrole,
                frame: $0.frame, minimized: $0.minimized, standardWindowNumber: $0.standardWindowNumber)
        })
        for index in matches.indices where matches[index].confidence == .unknown {
            let match = numbered[index]
            guard match.confidence == .corroboratedMetadata, match.axCandidateIndices.count == 1,
                  let candidate = match.axCandidateIndices.first,
                  ax[candidate].standardWindowNumber == cg[index].windowID,
                  ax[candidate].subrole == "AXStandardWindow" else { continue }
            matches[index] = match
        }
        return matches
    }
}
