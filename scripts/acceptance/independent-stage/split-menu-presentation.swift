// Evidence from the original app menu. A missing AX read carries no selection state.
enum SplitMenuPresentation: String {
    case unknown, open, closed

    static func classify(reliable: Bool, selected: Bool?, selectedByParent: Bool?,
                         shown: Bool, knownNoMenu: Bool, hitKnown: Bool, exactHit: Bool,
                         openedEvent: Bool, closedEvent: Bool) -> Self {
        guard reliable, !(openedEvent && closedEvent),
              selected == nil || selectedByParent == nil || selected == selectedByParent else { return .unknown }
        if hitKnown && exactHit {
            return !closedEvent && (shown || openedEvent || selected == true || selectedByParent == true) ? .open : .unknown
        }
        guard !shown, !openedEvent, selected != true, selectedByParent != true else { return .unknown }
        let deselected = selected == false || selectedByParent == false
        let confirmedClosed = deselected && (hitKnown || knownNoMenu || (selected == false && selectedByParent == false))
        return confirmedClosed || (closedEvent && (deselected || hitKnown)) ? .closed : .unknown
    }
}
