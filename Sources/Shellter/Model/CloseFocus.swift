/// Which tab gets the focus when tabs close.
enum CloseFocus {
    /// The tab to select after the tabs in `closing` close, with `selected` among them.
    /// `groups` holds the tab IDs per project, in sidebar order.
    /// The focus stays in the project: on the tab above, else on the tab below. When the
    /// project closes, the focus goes to the last tab of the project above, else to the
    /// first tab of the project below.
    static func next<ID: Hashable>(after selected: ID, closing: Set<ID>, groups: [[ID]]) -> ID? {
        guard let g = groups.firstIndex(where: { $0.contains(selected) }),
              let i = groups[g].firstIndex(of: selected) else { return nil }
        let open = { (id: ID) in !closing.contains(id) }
        let tabs = groups[g]
        if let id = tabs[..<i].last(where: open) ?? tabs[(i + 1)...].first(where: open) { return id }
        for group in groups[..<g].reversed() {
            if let id = group.last(where: open) { return id }
        }
        for group in groups[(g + 1)...] {
            if let id = group.first(where: open) { return id }
        }
        return nil
    }
}
