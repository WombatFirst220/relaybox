/// Marking many items at once – for „Fertig“ and „Löschen“ in the app, the cockpit and `rb`. Pure functions on item ids,
/// so the app (one column), the cockpit (one group) and the tests share the same rules.
public enum BatchMarks {
    /// How many of `group` are marked: none, some or all (an empty group counts as none).
    public enum State: Equatable, Sendable { case none, some, all }

    public static func state(of group: [String], marked: Set<String>) -> State {
        let n = group.filter { marked.contains($0) }.count
        if n == 0 { return .none }
        return n == group.count ? .all : .some
    }

    /// „Alle markieren“ for one group: are all of it marked already, they are unmarked; otherwise all of it is marked.
    /// Marks outside the group stay as they are.
    public static func toggleAll(_ group: [String], in marked: Set<String>) -> Set<String> {
        if state(of: group, marked: marked) == .all { return marked.subtracting(group) }
        return marked.union(group)
    }

    /// Shift-click: everything between the last clicked item (`anchor`) and `target` in `ordered`, both included. Is
    /// the anchor not in this list (another column, gone, none yet), only the target.
    public static func range(from anchor: String?, to target: String, in ordered: [String]) -> [String] {
        guard let t = ordered.firstIndex(of: target) else { return [] }
        guard let anchor, let a = ordered.firstIndex(of: anchor) else { return [target] }
        return Array(ordered[min(a, t)...max(a, t)])
    }

    /// The marks after a shift-click on `target`: the range is set to the state the target gets (marked, if it was not
    /// marked before – otherwise unmarked), as in Finder and Mail.
    public static func shiftClick(anchor: String?, target: String, in ordered: [String], marked: Set<String>) -> Set<String> {
        let span = range(from: anchor, to: target, in: ordered)
        return marked.contains(target) ? marked.subtracting(span) : marked.union(span)
    }
}
