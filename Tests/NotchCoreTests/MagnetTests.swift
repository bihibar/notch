import XCTest
@testable import NotchCore

final class MagnetTests: XCTestCase {
    private func at(_ x: Double, _ y: Double) -> Magnet { Magnet(x: x, y: y, width: 140, height: 24) }

    func testPullsMoreTheNearerItIs() {
        XCTAssertEqual(at(0, 400), Magnet())
        XCTAssertEqual(at(900, 5).pull, 0)
        XCTAssertEqual(at(0, 10).pull, 1)
        let way = stride(from: 170.0, through: 24, by: -10).map { at(0, $0).pull }
        XCTAssertEqual(way, way.sorted())
        // No sudden start.
        XCTAssertLessThan(at(0, 24 + Magnet.reach - 10).pull, 0.03)
    }

    func testLeansTowardThePointer() {
        XCTAssertEqual(at(0, 60).side, 0)
        XCTAssertLessThan(at(-100, 60).side, 0)
        XCTAssertEqual(at(-100, 60).side, -at(100, 60).side)
        XCTAssertEqual(at(-100, 60).pull, at(100, 60).pull)
    }
}
