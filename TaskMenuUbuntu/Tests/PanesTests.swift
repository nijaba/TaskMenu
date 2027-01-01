import XCTest
@testable import TaskMenu

/// Sharing the window among its panes. The layout itself is tested on the Mac.
final class PanesTests: XCTestCase {
    func testPanesShareTheLengthWithoutTheLinesBetween() {
        let lengths = PaneSplit.lengths(of: 1000 + PaneSplit.line, fractions: [0.25, 0.75], minimums: [100, 100])
        XCTAssertEqual(lengths, [250, 750])
        XCTAssertEqual(PaneSplit.lengths(of: 777, fractions: [1.0 / 3, 1.0 / 3, 1.0 / 3], minimums: [0, 0, 0]).reduce(0, +),
                       777 - 2 * PaneSplit.line)
    }

    func testAPaneKeepsItsMinimumWhileTheOthersHaveRoom() {
        let lengths = PaneSplit.lengths(of: 500 + PaneSplit.line, fractions: [0.1, 0.9], minimums: [200, 200])
        XCTAssertEqual(lengths, [200, 300])
    }

    func testNoRoomForTheMinimumsStillGivesLengths() {
        let lengths = PaneSplit.lengths(of: 100, fractions: [0.5, 0.5], minimums: [200, 200])
        XCTAssertTrue(lengths.allSatisfy { $0 >= 0 })
        XCTAssertLessThanOrEqual(lengths.reduce(0, +), 100)
    }

    func testDraggingALineChangesOnlyThePanesBesideIt() {
        let fractions = PaneSplit.fractions(moving: 0, by: 100, lengths: [300, 300, 400], minimums: [100, 100, 100])
        XCTAssertEqual(fractions, [0.4, 0.2, 0.4])
    }

    func testDraggingALineStopsAtTheMinimums() {
        XCTAssertEqual(PaneSplit.fractions(moving: 0, by: 900, lengths: [500, 500], minimums: [100, 200]), [0.8, 0.2])
        XCTAssertEqual(PaneSplit.fractions(moving: 0, by: -900, lengths: [500, 500], minimums: [100, 200]), [0.1, 0.9])
    }

    func testAPaneDocksAtTheClosestEdge() {
        XCTAssertEqual(PaneFrame.edge(atX: 0.1, y: 0.4), .left)
        XCTAssertEqual(PaneFrame.edge(atX: 0.9, y: 0.4), .right)
        XCTAssertEqual(PaneFrame.edge(atX: 0.5, y: 0.1), .up)
        XCTAssertEqual(PaneFrame.edge(atX: 0.6, y: 0.95), .down)
    }

    func testNotesGetMoreLinesInAWiderList() {
        let lines = { (width: Int, isInPanes: Bool) in
            PaneRoom(width: width, height: 500, tier: .compact, isAlone: !isInPanes, isInPanes: isInPanes, isWindowCramped: false).notesLines
        }
        XCTAssertEqual([380, 400, 560].map { lines($0, false) }, [1, 2, 3])
        XCTAssertEqual([300, 380, 560].map { lines($0, true) }, [1, 2, 3])
    }

    func testASmallPaneLeavesOutWhatHasNoRoom() {
        let small = PaneRoom(width: 280, height: 500, tier: .wide, isAlone: false, isInPanes: true, isWindowCramped: false)
        XCTAssertFalse(small.hasHeaderButtons)
        XCTAssertFalse(small.hasCount)
        XCTAssertFalse(small.hasWindowButtons)
        XCTAssertEqual(small.notesLines, 1)
        let low = PaneRoom(width: 600, height: 200, tier: .wide, isAlone: false, isInPanes: true, isWindowCramped: false)
        XCTAssertTrue(low.isCramped)
        XCTAssertFalse(low.hasSupportCard)
        XCTAssertTrue(small.hasSupportCard)
        let cardHeights = [419, 420].map {
            PaneRoom(width: 240, height: $0, tier: .wide, isAlone: false, isInPanes: true, isWindowCramped: false).hasSupportCard
        }
        XCTAssertEqual(cardHeights, [false, true])
        let tiny = PaneRoom(width: 170, height: 300, tier: .tiny, isAlone: true, isInPanes: false, isWindowCramped: true)
        XCTAssertTrue(tiny.isTiny)
        XCTAssertFalse(tiny.hasSupportCard)
        XCTAssertFalse(tiny.hasCount)
    }
}
