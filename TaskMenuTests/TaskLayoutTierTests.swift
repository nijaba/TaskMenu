import CoreGraphics
import XCTest
@testable import TaskMenu

/// Window layout tiers by content size, with 16 pt of hysteresis so a
/// window resting on a boundary does not flip back and forth.
final class TaskLayoutTierTests: XCTestCase {
    private func tier(_ width: CGFloat, _ height: CGFloat, after previous: TaskLayoutTier? = nil) -> TaskLayoutTier {
        TaskLayoutTier.tier(for: CGSize(width: width, height: height), previous: previous)
    }

    func testWidthThresholds() {
        XCTAssertEqual(tier(160, 300), .tiny)
        // Tiny reaches 480 pt, twice its first 240 pt, so a narrow
        // window beside other apps keeps the short layout longer.
        XCTAssertEqual(tier(239, 500), .tiny)
        XCTAssertEqual(tier(320, 480), .tiny)
        XCTAssertEqual(tier(479, 500), .tiny)
        XCTAssertEqual(tier(480, 500), .compact)
        XCTAssertEqual(tier(520, 480), .compact)
        // Wide starts where the editor (320 pt) and a usable list fit side
        // by side; it was 480 before the editor came in.
        XCTAssertEqual(tier(559, 500), .compact)
        XCTAssertEqual(tier(560, 500), .wide)
        XCTAssertEqual(tier(799, 500), .wide)
        XCTAssertEqual(tier(800, 500), .twoLists)
        XCTAssertEqual(tier(1400, 900), .twoLists)
    }

    func testAShortWindowIsTinyAtAnyWidth() {
        XCTAssertEqual(tier(500, 199), .tiny)
        XCTAssertEqual(tier(500, 200), .compact)
        XCTAssertEqual(tier(1200, 150), .tiny)
    }

    func testLeavingTinyNeedsSixteenPointsMore() {
        XCTAssertEqual(tier(490, 400, after: .tiny), .tiny)
        XCTAssertEqual(tier(496, 400, after: .tiny), .compact)
        XCTAssertEqual(tier(520, 210, after: .tiny), .tiny)
        XCTAssertEqual(tier(520, 216, after: .tiny), .compact)
    }

    func testDroppingToTinyNeedsSixteenPointsLess() {
        XCTAssertEqual(tier(470, 400, after: .compact), .compact)
        XCTAssertEqual(tier(463, 400, after: .compact), .tiny)
        XCTAssertEqual(tier(520, 190, after: .compact), .compact)
        XCTAssertEqual(tier(520, 183, after: .compact), .tiny)
    }

    func testHysteresisBetweenTheWiderTiers() {
        XCTAssertEqual(tier(570, 500, after: .compact), .compact)
        XCTAssertEqual(tier(576, 500, after: .compact), .wide)
        XCTAssertEqual(tier(550, 500, after: .wide), .wide)
        XCTAssertEqual(tier(543, 500, after: .wide), .compact)
        XCTAssertEqual(tier(810, 500, after: .wide), .wide)
        XCTAssertEqual(tier(816, 500, after: .wide), .twoLists)
        XCTAssertEqual(tier(790, 500, after: .twoLists), .twoLists)
        XCTAssertEqual(tier(783, 500, after: .twoLists), .wide)
    }

    func testABigJumpIgnoresThePreviousTier() {
        XCTAssertEqual(tier(1000, 600, after: .tiny), .twoLists)
        XCTAssertEqual(tier(180, 600, after: .twoLists), .tiny)
    }
}
