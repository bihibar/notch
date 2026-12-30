import XCTest
@testable import NotchCore

final class SwipeTuckTests: XCTestCase {
    private func swipe(_ tuck: inout SwipeTuck, _ progress: [Double], isSideways: Bool = false) -> [Double] {
        progress.map { tuck.moved($0, isSideways: isSideways) }
    }

    func testGoesAndComesBackWithTheFingersButNeverHalfway() {
        var tuck = SwipeTuck()
        XCTAssertEqual(swipe(&tuck, [-0.02, -0.05, -0.1, -0.3, -0.3, -0.27, -0.2, -0.22, -0.3]), [0, 0, 1, 1, 1, 1, 0, 0, 1])
        XCTAssertEqual(tuck.ended(wentThrough: false, isSideways: false), 0)
        XCTAssertFalse(tuck.isMoving)
    }

    func testLettingGoOnTheWayBackBringsItBack() {
        var tuck = SwipeTuck()
        _ = swipe(&tuck, [-0.1, -0.3, -0.35, -0.2])
        XCTAssertEqual(tuck.ended(wentThrough: true, isSideways: false), 0)
        XCTAssertFalse(tuck.isMissionControl)
        // The next one starts afresh.
        XCTAssertEqual(swipe(&tuck, [-0.05, -0.2]), [0, 1])
        XCTAssertEqual(tuck.ended(wentThrough: true, isSideways: false), 1)
    }

    func testOutOfMissionControlOnAnotherDesktop() {
        var tuck = SwipeTuck()
        _ = swipe(&tuck, [-0.1, -0.6])
        XCTAssertEqual(tuck.ended(wentThrough: true, isSideways: false), 1)
        XCTAssertEqual(swipe(&tuck, [0.1, 0.5], isSideways: true), [1, 1])
        XCTAssertEqual(tuck.ended(wentThrough: true, isSideways: true), 1)
        XCTAssertEqual(swipe(&tuck, [0.03, 0.2, 0.1]), [1, 0, 1])
        XCTAssertEqual(tuck.ended(wentThrough: false, isSideways: false), 1)
        XCTAssertEqual(swipe(&tuck, [0.1, 0.5]), [0, 0])
        XCTAssertEqual(tuck.ended(wentThrough: true, isSideways: false), 0)
        XCTAssertFalse(tuck.isMissionControl)
    }

    func testStaysPutOtherwise() {
        var tuck = SwipeTuck()
        XCTAssertEqual(swipe(&tuck, [0.1, 0.6], isSideways: true), [0, 0])
        XCTAssertEqual(tuck.ended(wentThrough: true, isSideways: true), 0)
        XCTAssertEqual(swipe(&tuck, [0.1, 0.6]), [0, 0], "Down on the desktop")
        XCTAssertEqual(tuck.ended(wentThrough: true, isSideways: false), 0)
        XCTAssertFalse(tuck.isMissionControl)
    }
}
