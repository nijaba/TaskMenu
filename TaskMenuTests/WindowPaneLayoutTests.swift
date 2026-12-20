import XCTest
@testable import TaskMenu

/// The window's pane tree on its own: the starting layouts, split, close,
/// move, roles, docking a dragged pane, divider shares, minimum sizes and
/// the checks on a stored layout.
final class WindowPaneLayoutTests: XCTestCase {
    private let a = TaskListPaneID(rawValue: "a")
    private let b = TaskListPaneID(rawValue: "b")
    private let c = TaskListPaneID(rawValue: "c")
    private let editor = WindowPaneLayout.editorPaneID

    private func list(_ id: TaskListPaneID) -> WindowPaneLeaf { WindowPaneLeaf(paneID: id, role: .list) }

    /// a | editor
    private var listAndEditor: WindowPaneLayout {
        WindowPaneLayout(root: .split(WindowPaneSplit(
            axis: .horizontal,
            children: [.leaf(list(a)), .leaf(WindowPaneLeaf(paneID: editor, role: .editor))],
            fractions: [0.5, 0.5]
        )))
    }

    // MARK: - Starting layouts

    func testTheInitialLayoutIsTheListThenTheEditor() {
        let layout = WindowPaneLayout.initial(editorFraction: 0.4)
        XCTAssertEqual(layout.leaves.map(\.paneID), [.primary, editor])
        XCTAssertEqual(layout.leaves.map(\.role), [.list, .editor])
        guard case let .split(split) = layout.root else { return XCTFail("a split") }
        XCTAssertEqual(split.axis, .horizontal)
        XCTAssertEqual(split.fractions[1], 0.4, accuracy: 0.0001)
        XCTAssertTrue(layout.isValid)
    }

    func testSideBySideStartsWithTwoListsAndTheEditor() {
        let layout = WindowPaneLayout.initial(sideBySide: true)
        XCTAssertEqual(layout.leaves.map(\.paneID), [.primary, .secondary, editor])
        XCTAssertTrue(layout.isValid)
    }

    // MARK: - Split

    func testSplitRightAddsASiblingSharingThePanesRoom() {
        var layout = listAndEditor
        XCTAssertTrue(layout.insert(list(b), beside: a, toward: .right))
        XCTAssertEqual(layout.leaves.map(\.paneID), [a, b, editor])
        guard case let .split(split) = layout.root else { return XCTFail("a split") }
        XCTAssertEqual(split.fractions, [0.25, 0.25, 0.5])
    }

    func testSplitDownNestsAVerticalSplit() {
        var layout = listAndEditor
        XCTAssertTrue(layout.insert(list(b), beside: a, toward: .down))
        guard case let .split(root) = layout.root, case let .split(column) = root.children[0] else {
            return XCTFail("a column inside the row")
        }
        XCTAssertEqual(column.axis, .vertical)
        XCTAssertEqual(column.children.map(\.leaves).flatMap { $0 }.map(\.paneID), [a, b])
        XCTAssertEqual(root.fractions, [0.5, 0.5], "the editor keeps its share")
    }

    func testSplitRefusesAnUnknownPaneOrADuplicate() {
        var layout = listAndEditor
        XCTAssertFalse(layout.insert(list(b), beside: c, toward: .right))
        XCTAssertFalse(layout.insert(list(a), beside: editor, toward: .right))
        XCTAssertEqual(layout, listAndEditor)
    }

    // MARK: - Close

    func testClosingGivesTheShareToThePaneBefore() {
        var layout = listAndEditor
        layout.insert(list(b), beside: a, toward: .right)
        XCTAssertTrue(layout.close(b))
        XCTAssertEqual(layout, listAndEditor)
    }

    func testClosingTheLastPaneOfAColumnRemovesTheColumn() {
        var layout = listAndEditor
        layout.insert(list(b), beside: a, toward: .down)
        XCTAssertTrue(layout.close(a))
        XCTAssertEqual(layout.leaves.map(\.paneID), [b, editor])
        guard case let .split(root) = layout.root else { return XCTFail("a split") }
        XCTAssertEqual(root.axis, .horizontal)
        XCTAssertEqual(root.children.count, 2)
    }

    func testTheLastListCannotClose() {
        var layout = listAndEditor
        XCTAssertFalse(layout.canClose(a))
        XCTAssertFalse(layout.close(a))
        XCTAssertTrue(layout.canClose(editor))
        XCTAssertTrue(layout.close(editor))
        XCTAssertEqual(layout.root, .leaf(list(a)))
        XCTAssertFalse(layout.canClose(a), "the only pane stays")
    }

    // MARK: - Roles

    func testOnlyOneEditorAndAlwaysOneList() {
        var layout = listAndEditor
        layout.insert(list(b), beside: a, toward: .right)
        XCTAssertFalse(layout.canSetRole(a, to: .editor), "there is an editor already")
        XCTAssertTrue(layout.setRole(editor, to: .list))
        XCTAssertNil(layout.editorLeaf)
        XCTAssertTrue(layout.setRole(a, to: .editor))
        XCTAssertEqual(layout.editorLeaf?.paneID, a)

        var single = WindowPaneLayout(root: .leaf(list(a)))
        XCTAssertFalse(single.setRole(a, to: .editor), "the last list stays a list")
    }

    // MARK: - Move

    func testMoveSwapsWithTheNeighborAndKeepsTheShares() {
        var layout = listAndEditor
        layout.insert(list(b), beside: a, toward: .right)
        XCTAssertEqual(layout.neighbor(of: a, toward: .right), b)
        XCTAssertNil(layout.neighbor(of: a, toward: .left))
        XCTAssertNil(layout.neighbor(of: a, toward: .up))
        XCTAssertTrue(layout.move(a, toward: .right))
        XCTAssertEqual(layout.leaves.map(\.paneID), [b, a, editor])
        guard case let .split(split) = layout.root else { return XCTFail("a split") }
        XCTAssertEqual(split.fractions, [0.25, 0.25, 0.5])
    }

    func testMovingAcrossAColumnReachesItsNearestPane() {
        // (a over b) | editor
        var layout = listAndEditor
        layout.insert(list(b), beside: a, toward: .down)
        XCTAssertEqual(layout.neighbor(of: a, toward: .down), b)
        XCTAssertEqual(layout.neighbor(of: b, toward: .right), editor)
        XCTAssertEqual(layout.neighbor(of: editor, toward: .left), b, "the column's last pane")
        XCTAssertNil(layout.neighbor(of: editor, toward: .up))
        XCTAssertTrue(layout.move(editor, toward: .left))
        XCTAssertEqual(layout.leaves.map(\.paneID), [a, editor, b])
    }

    // MARK: - Dock

    func testDockingMovesAPaneBesideAnother() {
        // a | b | editor, then b docks below the editor.
        var layout = listAndEditor
        layout.insert(list(b), beside: a, toward: .right)
        XCTAssertTrue(layout.dock(b, beside: editor, toward: .down))
        XCTAssertEqual(layout.leaves.map(\.paneID), [a, editor, b])
        guard case let .split(root) = layout.root, case let .split(column) = root.children[1] else {
            return XCTFail("a column on the right")
        }
        XCTAssertEqual(column.axis, .vertical)
        XCTAssertEqual(root.fractions.reduce(0, +), 1, accuracy: 0.0001)
        XCTAssertTrue(layout.isValid)
    }

    func testDockingOnItselfDoesNothing() {
        var layout = listAndEditor
        XCTAssertFalse(layout.dock(a, beside: a, toward: .left))
        XCTAssertEqual(layout, listAndEditor)
    }

    func testDockingTheOtherSideOfTheSamePairSwapsThem() {
        var layout = listAndEditor
        XCTAssertTrue(layout.dock(editor, beside: a, toward: .left))
        XCTAssertEqual(layout.leaves.map(\.paneID), [editor, a])
    }

    // MARK: - Shares and sizes

    func testDraggedSharesAreStoredAddingUpToOne() {
        var layout = listAndEditor
        XCTAssertTrue(layout.setFractions([300, 100], atSplit: []))
        guard case let .split(split) = layout.root else { return XCTFail("a split") }
        XCTAssertEqual(split.fractions, [0.75, 0.25])
        XCTAssertFalse(layout.setFractions([1], atSplit: []), "one share for two panes")
        XCTAssertFalse(layout.setFractions([0.5, 0.5], atSplit: [0]), "not a split")
    }

    func testMinimumSizeAddsAcrossAndTakesTheLargestAlong() {
        var layout = listAndEditor
        XCTAssertEqual(layout.minimumSize, WindowPaneSize(width: 240 + 1 + 280, height: 220))
        layout.insert(list(b), beside: a, toward: .down)
        XCTAssertEqual(layout.minimumSize, WindowPaneSize(width: 521, height: 321))
        XCTAssertTrue(layout.fits(WindowPaneSize(width: 600, height: 400)))
        XCTAssertFalse(layout.fits(WindowPaneSize(width: 500, height: 400)))
        XCTAssertFalse(layout.canSplit(a, toward: .right, in: WindowPaneSize(width: 700, height: 400)))
        XCTAssertTrue(layout.canSplit(a, toward: .right, in: WindowPaneSize(width: 800, height: 400)))
    }

    // MARK: - Stored layouts

    func testALayoutRoundTripsThroughJSON() throws {
        var layout = listAndEditor
        layout.insert(list(b), beside: a, toward: .down)
        let data = try JSONEncoder().encode(layout)
        XCTAssertEqual(try JSONDecoder().decode(WindowPaneLayout.self, from: data), layout)
    }

    func testBrokenLayoutsAreRejected() {
        let noList = WindowPaneLayout(root: .leaf(WindowPaneLeaf(paneID: editor, role: .editor)))
        XCTAssertFalse(noList.isValid)
        let twice = WindowPaneLayout(root: .split(WindowPaneSplit(
            axis: .horizontal, children: [.leaf(list(a)), .leaf(list(a))], fractions: [0.5, 0.5]
        )))
        XCTAssertFalse(twice.isValid)
        let badShares = WindowPaneLayout(root: .split(WindowPaneSplit(
            axis: .horizontal, children: [.leaf(list(a)), .leaf(list(b))], fractions: [1]
        )))
        XCTAssertFalse(badShares.isValid)
    }

    func testDockEdgeIsTheClosestEdge() {
        let bounds = NSRect(x: 0, y: 0, width: 400, height: 200)
        XCTAssertEqual(WindowPaneLeafViewEdge.edge(NSPoint(x: 10, y: 100), bounds), .left)
        XCTAssertEqual(WindowPaneLeafViewEdge.edge(NSPoint(x: 390, y: 100), bounds), .right)
        XCTAssertEqual(WindowPaneLeafViewEdge.edge(NSPoint(x: 200, y: 190), bounds), .up)
        XCTAssertEqual(WindowPaneLeafViewEdge.edge(NSPoint(x: 200, y: 10), bounds), .down)
    }
}

/// `WindowPaneLeafView.dockEdge` lives on a main-actor view; this hops there.
private enum WindowPaneLeafViewEdge {
    static func edge(_ point: NSPoint, _ bounds: NSRect) -> WindowPaneDirection {
        MainActor.assumeIsolated { WindowPaneLeafView.dockEdge(for: point, in: bounds) }
    }
}
