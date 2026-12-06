@main enum SplitMenuPresentationTests {
    static func main() {
        func read(_ selected: Bool? = nil, parent: Bool? = nil, shown: Bool = false, noMenu: Bool = false,
                  hit: Bool? = nil, opened: Bool = false, closed: Bool = false,
                  reliable: Bool = true) -> SplitMenuPresentation {
            .classify(reliable: reliable, selected: selected, selectedByParent: parent,
                      shown: shown, knownNoMenu: noMenu, hitKnown: hit != nil, exactHit: hit == true,
                      openedEvent: opened, closedEvent: closed)
        }

        // A live screen hit and a positive observation from the retained menu chain.
        precondition(read(true, hit: true) == .open)
        precondition(read(parent: true, hit: true) == .open)
        precondition(read(shown: true, hit: true) == .open)
        precondition(read(hit: true, opened: true) == .open)
        precondition(read(false, parent: false) == .closed)
        precondition(read(parent: false, hit: false) == .closed)
        precondition(read(false, noMenu: true) == .closed)
        precondition(read(false) == .unknown && read(parent: false) == .unknown)
        precondition(read(closed: true, reliable: true) == .unknown)
        precondition(read(hit: false, closed: true) == .closed)
        precondition(read() == .unknown && read(hit: false) == .unknown)
        precondition(read(hit: true) == .unknown && read(opened: true) == .unknown)
        precondition(read(true, hit: false) == .unknown)
        precondition(read(false, shown: true) == .unknown)
        precondition(read(false, parent: true, hit: true) == .unknown)
        precondition(read(true, hit: true, closed: true) == .unknown)
        precondition(read(true, hit: true, opened: true, closed: true) == .unknown)
        precondition(read(false, reliable: false) == .unknown)
        precondition(read(hit: true, opened: true, reliable: false) == .unknown)
    }
}
