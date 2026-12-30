import XCTest
@testable import NotchCore

final class AlarmTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }()

    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0, month: Int = 12, year: Int = 2026) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    func testNextTime() {
        // December 30, 2026 is a Wednesday.
        let seven = Alarm(time: "07:00")!
        XCTAssertEqual(seven.next(after: date(30, 6), calendar: calendar), date(30, 7))
        XCTAssertEqual(seven.next(after: date(30, 7), calendar: calendar), date(31, 7))
        let weekdays = Alarm(time: "07:00", days: "weekdays")!
        XCTAssertEqual(weekdays.next(after: date(1, 8, month: 1, year: 2027), calendar: calendar), date(4, 7, month: 1, year: 2027))
        XCTAssertEqual(Alarm(time: "07:00", days: "Monday and Fridays")?.days, [2, 6])
        // 2:30 doesn't exist on the night the clocks go forward.
        XCTAssertEqual(Alarm(time: "02:30")!.next(after: date(28, 1, month: 3, year: 2027), calendar: calendar), date(28, 3, month: 3, year: 2027))
        for bad in ["7", "24:00", "07:60", "soon"] { XCTAssertNil(Alarm(time: bad), bad) }
        XCTAssertNil(Alarm(time: "07:00", days: "someday"))
    }

    func testDescription() {
        let locale = Locale(identifier: "en_GB"), now = date(30, 22)
        func text(_ date: Date) -> String { Alarm.describe(date, now: now, calendar: calendar, locale: locale) }
        XCTAssertEqual(text(date(30, 23)), "23:00")
        XCTAssertEqual(text(date(31, 7)), "tomorrow at 7:00")
        XCTAssertEqual(text(date(1, 7, month: 1, year: 2027)), "Friday at 7:00")
        XCTAssertEqual(Alarm(time: "07:00", days: "weekdays")?.repeats, "weekdays")
    }

    func testSavedTimersFromBeforeAlarmsStillLoad() throws {
        let old = #"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","label":"Tea","end":0}"#
        XCTAssertNil(try JSONDecoder().decode(Countdown.self, from: Data(old.utf8)).alarm)
    }

    func testPlainRequests() {
        func parse(_ text: String) -> [String: String]? { QuickCommand.parse(text).flatMap { $0.tool == "set_alarm" ? $0.values : nil } }
        XCTAssertEqual(parse("set an alarm for 7am"), ["time": "07:00"])
        XCTAssertEqual(parse("Set an alarm for 7:30 PM."), ["time": "19:30"])
        XCTAssertEqual(parse("can u wake me up at 6:45"), ["time": "06:45"])
        XCTAssertEqual(parse("alarm at 12 am"), ["time": "00:00"])
        XCTAssertEqual(parse("set an alarm for 12pm every day"), ["time": "12:00", "days": "every day"])
        XCTAssertEqual(parse("wake me up at 7 on weekdays"), ["time": "07:00", "days": "weekdays"])
        XCTAssertEqual(parse("set an alarm for 18:15"), ["time": "18:15"])
        for unclear in ["set an alarm for 7", "set an alarm for 7am tomorrow", "wake me up at 2", "set an alarm for 25", "set an alarm for 7:75am", "don't set an alarm for 7am", "cancel my alarm"] {
            XCTAssertNil(QuickCommand.parse(unclear), unclear)
        }
    }
}
