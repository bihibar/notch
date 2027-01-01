import XCTest
@testable import NotchCore

final class RecentlyDoneTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_000_000)
    private func session(_ id: String, _ state: AgentState, _ seconds: Double) -> AgentSession {
        AgentSession(id: id, cwd: "/code/" + id, state: state, since: start.addingTimeInterval(seconds))
    }

    func testDoneGoesAwayAfterAMoment() {
        var recent = RecentlyDone()
        let all = [session("a", .done, 0)]
        var now = recent.shown(all, now: start.addingTimeInterval(1))
        XCTAssertEqual(now.sessions.map(\.id), ["a"])
        XCTAssertEqual(now.until, start.addingTimeInterval(1 + RecentlyDone.stay))
        XCTAssertEqual(recent.shown(all, now: start.addingTimeInterval(8)).sessions.count, 1)
        now = recent.shown(all, now: start.addingTimeInterval(9.1))
        XCTAssertTrue(now.sessions.isEmpty)
        XCTAssertNil(now.until)
        // Asked something else, and done again.
        XCTAssertEqual(recent.shown([session("a", .working, 20)], now: start.addingTimeInterval(20)).sessions.count, 1)
        XCTAssertEqual(recent.shown([session("a", .done, 30)], now: start.addingTimeInterval(30)).sessions.count, 1)
        XCTAssertTrue(recent.shown([session("a", .done, 30)], now: start.addingTimeInterval(39)).sessions.isEmpty)
    }

    func testOnlyWhatsDoneGoesAway() {
        var recent = RecentlyDone()
        let all = [session("asks", .needsYou, 0), session("works", .working, 0), session("failed", .failed, 0), session("done", .done, 0), session("idle", .idle, 0)]
        XCTAssertEqual(recent.shown(all, now: start).sessions.map(\.id), ["asks", "works", "failed", "done"])
        XCTAssertEqual(recent.shown(all, now: start.addingTimeInterval(600)).sessions.map(\.id), ["asks", "works", "failed"])
    }

    func testFoundLateIsStillSeenButOldNewsIsnt() {
        var recent = RecentlyDone()
        let all = [session("late", .done, 0)]
        XCTAssertEqual(recent.shown(all, now: start.addingTimeInterval(14)).sessions.count, 1)
        XCTAssertEqual(recent.shown(all, now: start.addingTimeInterval(21)).sessions.count, 1)
        XCTAssertEqual(recent.shown(all, now: start.addingTimeInterval(23)).sessions.count, 0)
        var new = RecentlyDone()
        XCTAssertTrue(new.shown(all, now: start.addingTimeInterval(3600)).sessions.isEmpty)
    }
}
