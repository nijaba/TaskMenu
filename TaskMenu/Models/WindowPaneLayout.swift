import Foundation

/// What a pane of the resizable window shows.
enum WindowPaneRole: String, Codable, Sendable {
    /// A task list (or saved view), with its own picker, filter and quick add.
    case list
    /// The editor for the task selected in the list pane used last.
    case editor
}

/// Which way a split lays out its children.
enum WindowPaneAxis: String, Codable, Sendable {
    /// Side by side, left to right.
    case horizontal
    /// Stacked, top to bottom.
    case vertical
}

/// A direction on screen, for Split, Move and docking a dragged pane.
enum WindowPaneDirection: String, CaseIterable, Sendable {
    case left
    case right
    case up
    case down

    var axis: WindowPaneAxis {
        switch self {
        case .left, .right: .horizontal
        case .up, .down: .vertical
        }
    }

    /// Right and down come after the pane; left and up before it.
    var isForward: Bool { self == .right || self == .down }

    /// "Left", for menus.
    var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
}

/// One pane. Its id names it for as long as it exists; a list pane shows the
/// `TaskListPane` with that id, so the pane's list, sort and filter stay
/// when it moves or the window is rebuilt.
struct WindowPaneLeaf: Codable, Equatable, Sendable {
    var paneID: TaskListPaneID
    var role: WindowPaneRole
}

/// Panes laid out along one axis, each with its share of the length.
struct WindowPaneSplit: Codable, Equatable, Sendable {
    var axis: WindowPaneAxis
    var children: [WindowPaneNode]
    /// Each child's share, in order, adding up to 1.
    var fractions: [Double]
}

indirect enum WindowPaneNode: Codable, Equatable, Sendable {
    case leaf(WindowPaneLeaf)
    case split(WindowPaneSplit)

    /// Leaves left to right, top to bottom.
    var leaves: [WindowPaneLeaf] {
        switch self {
        case let .leaf(leaf): [leaf]
        case let .split(split): split.children.flatMap(\.leaves)
        }
    }
}

/// A width and height in points, Foundation-only so the layout stays a model.
struct WindowPaneSize: Equatable, Sendable {
    var width: Double
    var height: Double
}

/// The resizable window's panes: a tree of splits whose leaves are list or
/// editor panes. At least one pane is a list and at most one is the editor.
/// Every change goes through a method here that keeps those rules, so a
/// stored layout is always valid; the window hands it to `AppState`, which
/// persists it.
struct WindowPaneLayout: Codable, Equatable, Sendable {
    var root: WindowPaneNode

    /// The editor pane's id when the layout has one.
    static let editorPaneID = TaskListPaneID(rawValue: "editor")

    /// Hairline plus margin between two panes.
    static let dividerThickness: Double = 1
    static let minimumListSize = WindowPaneSize(width: 240, height: 160)
    static let minimumEditorSize = WindowPaneSize(width: 280, height: 220)

    /// List | editor, splitting the width by `editorFraction` (today's wide
    /// layout); with `sideBySide`, two lists then the editor.
    static func initial(sideBySide: Bool = false, editorFraction: Double = 0.5) -> WindowPaneLayout {
        let editorShare = min(max(editorFraction.isFinite ? editorFraction : 0.5, 0.2), 0.8)
        var children: [WindowPaneNode] = [.leaf(WindowPaneLeaf(paneID: .primary, role: .list))]
        if sideBySide {
            children.append(.leaf(WindowPaneLeaf(paneID: .secondary, role: .list)))
        }
        children.append(.leaf(WindowPaneLeaf(paneID: editorPaneID, role: .editor)))
        let listShare = (1 - editorShare) / Double(children.count - 1)
        let fractions = Array(repeating: listShare, count: children.count - 1) + [editorShare]
        return WindowPaneLayout(root: .split(WindowPaneSplit(axis: .horizontal, children: children, fractions: fractions)))
    }

    // MARK: - Queries

    var leaves: [WindowPaneLeaf] { root.leaves }
    var listLeaves: [WindowPaneLeaf] { leaves.filter { $0.role == .list } }
    var editorLeaf: WindowPaneLeaf? { leaves.first { $0.role == .editor } }

    func leaf(_ id: TaskListPaneID) -> WindowPaneLeaf? {
        leaves.first { $0.paneID == id }
    }

    /// Whether a layout read back from defaults keeps the rules: a list,
    /// at most one editor, no pane twice, and shares that fit their splits.
    var isValid: Bool {
        let ids = leaves.map(\.paneID)
        guard !listLeaves.isEmpty,
              leaves.filter({ $0.role == .editor }).count <= 1,
              Set(ids).count == ids.count
        else { return false }
        return Self.splitsAreValid(root)
    }

    private static func splitsAreValid(_ node: WindowPaneNode) -> Bool {
        guard case let .split(split) = node else { return true }
        return split.children.count >= 2
            && split.fractions.count == split.children.count
            && split.fractions.allSatisfy { $0.isFinite && $0 > 0 }
            && split.children.allSatisfy(splitsAreValid)
    }

    /// Close Pane: never the last list, never the only pane.
    func canClose(_ id: TaskListPaneID) -> Bool {
        guard let leaf = leaf(id), leaves.count > 1 else { return false }
        return leaf.role == .editor || listLeaves.count > 1
    }

    /// Show as Editor needs no editor yet and another list to keep; Show as
    /// List always works on the editor.
    func canSetRole(_ id: TaskListPaneID, to role: WindowPaneRole) -> Bool {
        guard let leaf = leaf(id), leaf.role != role else { return false }
        switch role {
        case .list:
            return true
        case .editor:
            return editorLeaf == nil && listLeaves.count > 1
        }
    }

    /// The pane a Move in `direction` swaps with: across the nearest split
    /// along that axis, the closest pane of the next (or previous) child.
    func neighbor(of id: TaskListPaneID, toward direction: WindowPaneDirection) -> TaskListPaneID? {
        guard let path = Self.path(to: id, in: root) else { return nil }
        // Walk up from the pane's own split to the root.
        for depth in stride(from: path.count - 1, through: 0, by: -1) {
            guard case let .split(split) = Self.node(at: Array(path.prefix(depth)), in: root),
                  split.axis == direction.axis
            else { continue }
            let index = path[depth]
            let siblingIndex = direction.isForward ? index + 1 : index - 1
            guard split.children.indices.contains(siblingIndex) else { continue }
            let siblingLeaves = split.children[siblingIndex].leaves
            return (direction.isForward ? siblingLeaves.first : siblingLeaves.last)?.paneID
        }
        return nil
    }

    // MARK: - Size

    /// The least room the panes need, dividers included.
    var minimumSize: WindowPaneSize { Self.minimumSize(of: root) }

    func fits(_ size: WindowPaneSize) -> Bool {
        let minimum = minimumSize
        return size.width >= minimum.width && size.height >= minimum.height
    }

    /// Whether a new list pane beside `id` would still fit in `size`.
    func canSplit(_ id: TaskListPaneID, toward direction: WindowPaneDirection, in size: WindowPaneSize) -> Bool {
        var copy = self
        guard copy.insert(WindowPaneLeaf(paneID: TaskListPaneID(rawValue: "probe"), role: .list), beside: id, toward: direction)
        else { return false }
        return copy.fits(size)
    }

    /// The layout without these panes, the others sharing their room. At
    /// least one pane stays.
    func hiding(_ hidden: [TaskListPaneID]) -> WindowPaneLayout {
        guard !hidden.isEmpty, let shown = Self.hiding(hidden, in: root) else { return self }
        return WindowPaneLayout(root: Self.normalized(shown))
    }

    private static func hiding(_ hidden: [TaskListPaneID], in node: WindowPaneNode) -> WindowPaneNode? {
        switch node {
        case let .leaf(leaf):
            return hidden.contains(leaf.paneID) ? nil : node
        case var .split(split):
            let shown = zip(split.children, split.fractions).compactMap { child, fraction in
                hiding(hidden, in: child).map { (node: $0, fraction: fraction) }
            }
            guard !shown.isEmpty else { return nil }
            split.children = shown.map(\.node)
            split.fractions = shown.map(\.fraction)
            return .split(split)
        }
    }

    /// The panes to hide so that the others fit in `size`: the editor first,
    /// because a task can still open over its list, then lists from the last
    /// one back, but never `active`. Panes that would not help are passed
    /// over. Those in `alreadyHidden` stay hidden while something has to be,
    /// so that using another list never swaps panes.
    func panesToHide(
        in size: WindowPaneSize,
        keeping active: TaskListPaneID,
        alreadyHidden: [TaskListPaneID] = []
    ) -> [TaskListPaneID] {
        let kept = leaf(active)?.role == .list ? active : listLeaves.first?.paneID
        let candidates = ([editorLeaf].compactMap { $0 } + listLeaves.reversed()).map(\.paneID).filter { $0 != kept }
        var hidden = alreadyHidden.filter(candidates.contains)
        while !hiding(hidden).fits(size) {
            let needed = hiding(hidden).minimumSize
            let rest = candidates.filter { !hidden.contains($0) }
            let helps = rest.first { id in
                let less = hiding(hidden + [id]).minimumSize
                return (needed.width > size.width && less.width < needed.width)
                    || (needed.height > size.height && less.height < needed.height)
            }
            guard let next = helps ?? rest.first else { break }
            hidden.append(next)
        }
        // Back in the opposite order, as far as there is room.
        for id in hidden.reversed() {
            let fewer = hidden.filter { $0 != id }
            if hiding(fewer).fits(size) { hidden = fewer }
        }
        return hidden
    }

    private static func minimumSize(of node: WindowPaneNode) -> WindowPaneSize {
        switch node {
        case let .leaf(leaf):
            return leaf.role == .list ? minimumListSize : minimumEditorSize
        case let .split(split):
            let sizes = split.children.map(minimumSize(of:))
            let dividers = dividerThickness * Double(max(split.children.count - 1, 0))
            switch split.axis {
            case .horizontal:
                return WindowPaneSize(
                    width: sizes.map(\.width).reduce(0, +) + dividers,
                    height: sizes.map(\.height).max() ?? 0
                )
            case .vertical:
                return WindowPaneSize(
                    width: sizes.map(\.width).max() ?? 0,
                    height: sizes.map(\.height).reduce(0, +) + dividers
                )
            }
        }
    }

    // MARK: - Changes

    /// Split Right / Split Down (and a dock): puts `leaf` beside the pane
    /// `id`, halving that pane's share. False when `id` is not in the layout
    /// or `leaf`'s id already is.
    @discardableResult
    mutating func insert(_ leaf: WindowPaneLeaf, beside id: TaskListPaneID, toward direction: WindowPaneDirection) -> Bool {
        guard self.leaf(leaf.paneID) == nil,
              let updated = Self.inserting(.leaf(leaf), beside: id, toward: direction, in: root)
        else { return false }
        root = Self.normalized(updated)
        return true
    }

    /// Close Pane: its share goes to the pane before it (or after, when it
    /// was first), and a split left with one pane disappears.
    @discardableResult
    mutating func close(_ id: TaskListPaneID) -> Bool {
        guard canClose(id), let updated = Self.removing(id, from: root) else { return false }
        root = Self.normalized(updated)
        return true
    }

    @discardableResult
    mutating func setRole(_ id: TaskListPaneID, to role: WindowPaneRole) -> Bool {
        guard canSetRole(id, to: role) else { return false }
        root = Self.mappingLeaves(root) { leaf in
            leaf.paneID == id ? WindowPaneLeaf(paneID: id, role: role) : leaf
        }
        return true
    }

    /// Move Left/Right/Up/Down: swaps the pane with its neighbor that way.
    /// Sizes stay where they are; the two panes trade places.
    @discardableResult
    mutating func move(_ id: TaskListPaneID, toward direction: WindowPaneDirection) -> Bool {
        guard let other = neighbor(of: id, toward: direction) else { return false }
        return swap(id, with: other)
    }

    /// The two panes trade places; sizes stay where they are.
    @discardableResult
    mutating func swap(_ id: TaskListPaneID, with other: TaskListPaneID) -> Bool {
        guard id != other, let leaf = leaf(id), let otherLeaf = self.leaf(other) else { return false }
        root = Self.mappingLeaves(root) { current in
            if current.paneID == id { return otherLeaf }
            if current.paneID == other { return leaf }
            return current
        }
        return true
    }

    /// A pane dragged by its header and dropped on `target`'s edge: it
    /// leaves its place and takes half of `target` on that side.
    @discardableResult
    mutating func dock(_ id: TaskListPaneID, beside target: TaskListPaneID, toward edge: WindowPaneDirection) -> Bool {
        guard id != target, let leaf = leaf(id), self.leaf(target) != nil,
              let removed = Self.removing(id, from: root)
        else { return false }
        guard let inserted = Self.inserting(.leaf(leaf), beside: target, toward: edge, in: Self.normalized(removed))
        else { return false }
        root = Self.normalized(inserted)
        return true
    }

    /// A divider was dragged: the split at `path` (child indices from the
    /// root) now shares its length by `fractions`.
    @discardableResult
    mutating func setFractions(_ fractions: [Double], atSplit path: [Int]) -> Bool {
        let total = fractions.reduce(0, +)
        guard total > 0, fractions.allSatisfy({ $0.isFinite && $0 > 0 }),
              case let .split(split) = Self.node(at: path, in: root),
              split.children.count == fractions.count,
              let updated = Self.replacingSplit(at: path, in: root, with: { split in
                  var split = split
                  split.fractions = fractions.map { $0 / total }
                  return split
              })
        else { return false }
        root = updated
        return true
    }

    /// The same while `hidden` panes are out of sight, `path` being the
    /// split's place without them: the shown panes divide the room they have
    /// together, and the hidden ones keep their shares. False when a split
    /// on screen has no counterpart here.
    @discardableResult
    mutating func setFractions(_ fractions: [Double], atSplit path: [Int], hiding hidden: [TaskListPaneID]) -> Bool {
        guard !hidden.isEmpty else { return setFractions(fractions, atSplit: path) }
        let total = fractions.reduce(0, +)
        guard total > 0,
              case let .split(shown) = Self.node(at: path, in: hiding(hidden).root),
              shown.children.count == fractions.count,
              let (fullPath, indices) = Self.splitSeparating(shown.children.map { Set($0.leaves.map(\.paneID)) }, in: root),
              case let .split(split) = Self.node(at: fullPath, in: root)
        else { return false }
        let room = indices.reduce(0) { $0 + split.fractions[$1] }
        var updated = split.fractions
        for (index, fraction) in zip(indices, fractions) {
            updated[index] = room * fraction / total
        }
        return setFractions(updated, atSplit: fullPath)
    }

    // MARK: - Tree helpers

    /// The split that has each group of panes in a child of its own: its path
    /// and those children.
    private static func splitSeparating(
        _ groups: [Set<TaskListPaneID>],
        in node: WindowPaneNode,
        path: [Int] = []
    ) -> (path: [Int], indices: [Int])? {
        guard case let .split(split) = node else { return nil }
        let childIDs = split.children.map { Set($0.leaves.map(\.paneID)) }
        let indices = groups.compactMap { group in childIDs.firstIndex { group.isSubset(of: $0) } }
        guard indices.count == groups.count, let first = indices.first else { return nil }
        if Set(indices).count == groups.count { return (path, indices) }
        guard Set(indices).count == 1 else { return nil }
        return splitSeparating(groups, in: split.children[first], path: path + [first])
    }

    private static func path(to id: TaskListPaneID, in node: WindowPaneNode) -> [Int]? {
        switch node {
        case let .leaf(leaf):
            return leaf.paneID == id ? [] : nil
        case let .split(split):
            for (index, child) in split.children.enumerated() {
                if let rest = path(to: id, in: child) { return [index] + rest }
            }
            return nil
        }
    }

    static func node(at path: [Int], in node: WindowPaneNode) -> WindowPaneNode? {
        guard let first = path.first else { return node }
        guard case let .split(split) = node, split.children.indices.contains(first) else { return nil }
        return self.node(at: Array(path.dropFirst()), in: split.children[first])
    }

    private static func replacingSplit(
        at path: [Int],
        in node: WindowPaneNode,
        with change: (WindowPaneSplit) -> WindowPaneSplit
    ) -> WindowPaneNode? {
        guard case var .split(split) = node else { return nil }
        guard let first = path.first else { return .split(change(split)) }
        guard split.children.indices.contains(first),
              let child = replacingSplit(at: Array(path.dropFirst()), in: split.children[first], with: change)
        else { return nil }
        split.children[first] = child
        return .split(split)
    }

    private static func inserting(
        _ new: WindowPaneNode,
        beside id: TaskListPaneID,
        toward direction: WindowPaneDirection,
        in node: WindowPaneNode
    ) -> WindowPaneNode? {
        switch node {
        case let .leaf(leaf):
            guard leaf.paneID == id else { return nil }
            let pair = direction.isForward ? [node, new] : [new, node]
            return .split(WindowPaneSplit(axis: direction.axis, children: pair, fractions: [0.5, 0.5]))
        case var .split(split):
            for (index, child) in split.children.enumerated() {
                if case let .leaf(leaf) = child, leaf.paneID == id, split.axis == direction.axis {
                    // Same axis: a sibling in this split, sharing the pane's room.
                    let half = split.fractions[index] / 2
                    split.fractions[index] = half
                    let insertAt = direction.isForward ? index + 1 : index
                    split.children.insert(new, at: insertAt)
                    split.fractions.insert(half, at: insertAt)
                    return .split(split)
                }
                if let updated = inserting(new, beside: id, toward: direction, in: child) {
                    split.children[index] = updated
                    return .split(split)
                }
            }
            return nil
        }
    }

    /// The tree without the pane `id`; nil when nothing is left (or `id`
    /// was the whole tree). Unchanged when `id` is not in it.
    private static func removing(_ id: TaskListPaneID, from node: WindowPaneNode) -> WindowPaneNode? {
        switch node {
        case let .leaf(leaf):
            return leaf.paneID == id ? nil : node
        case var .split(split):
            for (index, child) in split.children.enumerated() {
                guard path(to: id, in: child) != nil else { continue }
                if let updated = removing(id, from: child) {
                    split.children[index] = updated
                } else {
                    let share = split.fractions.remove(at: index)
                    split.children.remove(at: index)
                    if !split.children.isEmpty {
                        split.fractions[max(index - 1, 0)] += share
                    }
                }
                break
            }
            switch split.children.count {
            case 0: return nil
            case 1: return split.children[0]
            default: return .split(split)
            }
        }
    }

    private static func mappingLeaves(_ node: WindowPaneNode, _ transform: (WindowPaneLeaf) -> WindowPaneLeaf) -> WindowPaneNode {
        switch node {
        case let .leaf(leaf):
            return .leaf(transform(leaf))
        case var .split(split):
            split.children = split.children.map { mappingLeaves($0, transform) }
            return .split(split)
        }
    }

    /// Splits of one pane become that pane, a split inside a split along the
    /// same axis merges into its parent (keeping every pane's share), and
    /// shares add up to 1 again.
    static func normalized(_ node: WindowPaneNode) -> WindowPaneNode {
        guard case let .split(split) = node else { return node }
        var children: [WindowPaneNode] = []
        var fractions: [Double] = []
        let total = split.fractions.reduce(0, +)
        for (child, fraction) in zip(split.children, split.fractions) {
            let share = total > 0 ? fraction / total : 1 / Double(split.children.count)
            let child = normalized(child)
            if case let .split(inner) = child, inner.axis == split.axis {
                children += inner.children
                fractions += inner.fractions.map { $0 * share }
            } else {
                children.append(child)
                fractions.append(share)
            }
        }
        guard children.count > 1 else { return children.first ?? node }
        return .split(WindowPaneSplit(axis: split.axis, children: children, fractions: fractions))
    }
}
