import XCTest
@testable import NotchCore

final class HingeKeysTests: XCTestCase {
    func testStartsInTheMiddle() {
        XCTAssertEqual(HingeKeys(angle: 98).key, 7)
        // Nearly all the way open, only lower notes are left.
        XCTAssertEqual(HingeKeys(angle: 135).key, 14)
    }

    func testReachesEveryKeyBothWays() {
        var keys = HingeKeys(angle: 98), heard = Set<Int>()
        for angle in stride(from: 98.0, through: 125, by: 1) { keys.move(to: angle); heard.insert(keys.key) }
        for angle in stride(from: 125.0, through: 60, by: -1) { keys.move(to: angle); heard.insert(keys.key) }
        XCTAssertEqual(heard, Set(0..<HingeKeys.count))
    }

    func testDoesNotFlutterBetweenTwoKeys() {
        var keys = HingeKeys(angle: 100), changes = 0
        for angle in (0..<40).map({ 100 + Double($0 % 2) }) { let old = keys.key; keys.move(to: angle); changes += keys.key == old ? 0 : 1 }
        XCTAssertLessThanOrEqual(changes, 1)
    }

    func testFingersReachEveryKey() {
        XCTAssertEqual(Set(stride(from: 0.0, through: 1, by: 0.01).map { HingeKeys.key(at: $0) }), Set(0..<HingeKeys.count))
        let edge = 3.0 / 15
        XCTAssertEqual(HingeKeys.key(at: edge - 0.005, from: 3), 3)
        XCTAssertEqual(HingeKeys.key(at: edge + 0.005, from: 2), 2)
        XCTAssertEqual(HingeKeys.key(at: edge + 0.05, from: 2), 3)
    }

    func testNamesAndInvitation() {
        XCTAssertEqual((0..<8).map { HingeKeys.name(ofNote: HingeKeys.note(ofKey: $0)) }, ["C", "D", "E", "F", "G", "A", "B", "C"])
        XCTAssertEqual(HingeKeys.note(ofKey: 14), 24)
        for text in ["lets have fun", "Let’s have fun!", "LET'S HAVE FUN"] { XCTAssertTrue(HingeKeys.isInvitation(text)) }
        XCTAssertFalse(HingeKeys.isInvitation("lets have fun with this file"))
    }
}
