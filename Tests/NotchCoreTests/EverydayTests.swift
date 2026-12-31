@testable import NotchCore
import XCTest

final class EverydayTests: XCTestCase {
    private func only(_ line: String) -> Everyday? {
        let pieces = Drawing(line).pieces
        guard pieces.count == 1, case .everyday(let piece) = pieces[0] else { return nil }
        return piece
    }

    /// Every example in the guide has to be drawn, each as its own piece.
    func testEveryExampleIsDrawn() {
        let lines = Everyday.guide.split(separator: "\n").map(String.init)
        for line in lines { XCTAssertNotNil(only(line), line) }
        XCTAssertEqual(Drawing(Everyday.guide).pieces.count, lines.count - 1, "For and against are one piece.")
        for line in lines { XCTAssertTrue(Everyday.names.contains(String(line.prefix { $0 != ":" })), line) }
    }

    func testReading() {
        XCTAssertEqual(only("weather: Lisbon | sun | 24° | Sunny | 27° | 16°"), .weather(.init(place: "Lisbon", symbol: "sun.max.fill", now: "24°", sky: "Sunny", high: "27°", low: "16°")))
        XCTAssertEqual(only("weather: Lisbon | 24° | Rain"), .weather(.init(place: "Lisbon", symbol: "cloud.rain.fill", now: "24°", sky: "Rain", high: "", low: "")))
        XCTAssertEqual(only("forecast: Mon | rain | 18° | 11°"), .forecast([.init(name: "Mon", symbol: "cloud.rain.fill", low: 11, high: 18)]))
        XCTAssertEqual(only("forecast: Mon | snow | -11 | -2"), .forecast([.init(name: "Mon", symbol: "snowflake", low: -11, high: -2)]))
        XCTAssertEqual(only("sun: 6:12 AM | 6:40 PM"), .sun(rise: 372, set: 1120, zone: ""))
        XCTAssertEqual(only("flight: OSL 09:15 | LIS 13:50 | TP 755"), .flight(.init(from: "OSL", leaves: "09:15", to: "LIS", lands: "13:50", number: "TP 755", status: "")))
        XCTAssertEqual(only("trip: Home | Airport | 24 min | 12 km | car"), .trip(.init(from: "Home", to: "Airport", time: "24 min", detail: "12 km", symbol: "car.fill")))
        XCTAssertEqual(only("place: Cafe Mira | Coffee | 4.6 | 350 m"), .places([.init(name: "Cafe Mira", kind: "Coffee", stars: 4.6, facts: ["350 m"])]))
        XCTAssertEqual(only("parcel: Shoes | On its way | 2/4"), .parcel(.init(title: "Shoes", status: "On its way", arrives: "", step: 2, steps: 4)))
        XCTAssertEqual(only("sleep: 11:30 pm | 7 am"), .sleep(from: 1410, to: 420))
        XCTAssertEqual(only("match: Reds 2 | Blues 1 | 67'"), .match(.init(home: .init(label: "Reds", value: 2, text: "2"), away: .init(label: "Blues", value: 1, text: "1"), status: "67'", league: "")))
        XCTAssertEqual(only("month: 2027-02 | 3, 14 | Off"), .month(.init(year: 2027, month: 2, marked: [3, 14], label: "Off")))
        XCTAssertEqual(only("film: Dune | 2021 | 4.0"), .work(.init(title: "Dune", symbol: "film.fill", facts: ["2021"], stars: 4)))
        XCTAssertEqual(only("ingredient: Salt"), .ingredients([.init(title: "Salt", detail: "", end: "")]))
    }

    func testMoney() {
        guard case .bill(let bill)? = only("bill: Dinner | Rs 5,400 | 10% tip | 3 people") else { return XCTFail() }
        XCTAssertEqual(bill.each, 1980, accuracy: 0.001)
        XCTAssertEqual(Everyday.write(bill.each, bill.sign), "Rs 1,980")
        XCTAssertEqual(Everyday.write(28.8, "$"), "$28.80")
        XCTAssertEqual(Everyday.write(12, "NPR"), "NPR 12")
        for (amount, text) in [(0, "0"), (999.999, "1,000"), (1234567.891, "1,234,567.89"), (100_000, "100,000"), (-1500.5, "-1,500.50"), (-0.001, "0"), (0.5, "0.50")] { XCTAssertEqual(Everyday.write(amount, ""), text) }
        XCTAssertEqual(only("budget: Food | $320 | $400"), .budget([.init(name: "Food", sign: "$", spent: 320, limit: 400)]))
        XCTAssertNil(Everyday.money("4 people"))
        XCTAssertEqual(Everyday.money("96 €")?.amount, 96)
    }

    /// What can't be drawn is still shown as words.
    func testNothingIsLost() {
        for line in ["weather: no idea", "weather: Oslo | unknown | unknown", "sun: soon | later", "scale: 5 | many", "bill: Dinner | free", "sleep: 7 | 7", "clock: Mars | Mars/Base", "month: May | 3", "streak: 3 | maybe", "flight: later",
                     "match: Reds | Blues", "budget: Food | $1 | $0", "nutrition: 500 kcal", "date: someday", "bill: Dinner | $10 | 0 people"] {
            guard case .text(let text)? = Drawing(line).pieces.first else { XCTFail(line); continue }
            XCTAssertFalse(text.isEmpty)
        }
        for name in Everyday.names { for rest in ["", "|", "| | |", "a", "a | b", "a | b | c | d | e | f | g", "0 | 0 | 0", "-1 | 99999999999999999999 | -5", "9999-99 | 99"] { _ = Drawing("\(name): \(rest)").pieces } }
    }

    func testSeveralOfAKind() {
        XCTAssertEqual(Drawing("pro: A\npro: B\ncon: C").pieces, [.everyday(.weigh(pros: ["A", "B"], cons: ["C"]))])
        XCTAssertEqual(Drawing("clock: Rome | Europe/Rome\nclock: Tokyo | Asia/Tokyo").pieces.count, 1)
        XCTAssertEqual(Drawing("film: A | 1999\nfilm: B | 2001").pieces.count, 2)
    }

    func testForecast() throws {
        let hours = (0..<48).map { "\"2027-01-0\(1 + $0 / 24)T\($0 % 24 < 10 ? "0" : "")\($0 % 24):00\"" }.joined(separator: ",")
        let answer = Data("""
        {"timezone":"Europe/Oslo","current":{"time":"2027-01-01T09:15","temperature_2m":-2.4,"apparent_temperature":-7.6,"relative_humidity_2m":91,"weather_code":2,"wind_speed_10m":21.2,"is_day":1},
        "hourly":{"time":[\(hours)],"temperature_2m":[\((0..<48).map { "\($0)" }.joined(separator: ","))],"weather_code":[\([String](repeating: "71", count: 48).joined(separator: ","))],
        "precipitation_probability":[\([String](repeating: "40", count: 47).joined(separator: ",")),null],"is_day":[\([String](repeating: "1", count: 48).joined(separator: ","))]},
        "daily":{"time":["2027-01-01","2027-01-02"],"weather_code":[2,61],"temperature_2m_max":[1.6,3],"temperature_2m_min":[-4,0.2],"precipitation_probability_max":[1,2],
        "sunrise":["2027-01-01T09:18","2027-01-02T09:17"],"sunset":["2027-01-01T15:22","2027-01-02T15:23"]}}
        """.utf8)
        let today = try XCTUnwrap(Forecast.lines(from: answer, place: "Oslo")).split(separator: "\n").map(String.init)
        XCTAssertEqual(today[0], "weather: Oslo | partly | -2° | Partly cloudy | 2° | -4°")
        XCTAssertEqual(today[1], "hour: 10:00 | snow | 10° | 40%")
        XCTAssertEqual(today.count, 8)
        XCTAssertEqual(today.last, "(Only if asked: feels like -8°, humidity 91%, wind 21 km/h, chance of rain later 22:00 40%.)")
        let week = try XCTUnwrap(Forecast.lines(from: answer, place: "Oslo", show: .week))
        XCTAssertEqual(week, "title: Oslo\nforecast: Today | partly | -4 | 2\nforecast: Sat | rain | 0 | 3")
        XCTAssertEqual(Forecast.lines(from: answer, place: "Oslo", show: .sun), "sun: 09:18 | 15:22 | Europe/Oslo")
        let tomorrow = try XCTUnwrap(Forecast.lines(from: answer, place: "Oslo", day: "2027-01-02"))
        XCTAssertTrue(tomorrow.hasPrefix("weather: Oslo, Sat | rain | 3° | Light rain | 3° | 0°\nhour: 08:00 |"))
        XCTAssertNil(Forecast.lines(from: answer, place: "Oslo", day: "2027-03-02"))
        XCTAssertNil(Forecast.lines(from: Data("{}".utf8), place: "Oslo"))
        for piece in Drawing((today.dropLast() + week.split(separator: "\n").dropFirst().map(String.init)).joined(separator: "\n")).pieces { if case .everyday = piece { continue }; XCTFail("\(piece)") }
    }

    func testPlacesAndRates() {
        let found = Data(#"{"results":[{"name":"Portland","latitude":45.5,"longitude":-122.6,"country":"United States","country_code":"US","admin1":"Oregon"},{"name":"Portland","latitude":43.6,"longitude":-70.2,"country":"United States","country_code":"US","admin1":"Maine"}]}"#.utf8)
        XCTAssertEqual(Forecast.spot(in: found, for: "Portland")?.latitude, 45.5)
        XCTAssertEqual(Forecast.spot(in: found, for: "Portland, Maine")?.latitude, 43.6)
        XCTAssertNil(Forecast.spot(in: Data("{}".utf8), for: "Nowhere"))
        let rates = Data(#"{"rates":{"NPR":150.026264,"BTC":0.00002}}"#.utf8)
        XCTAssertEqual(Currency.line(from: rates, amount: 200, from: "usd", to: "npr"), "convert: 200 USD | 30,005.25 NPR")
        XCTAssertNil(Currency.line(from: rates, amount: 1, from: "USD", to: "XXX"))
        XCTAssertNil(Currency.address("../"))
    }
}

final class TerminalTests: XCTestCase {
    func testTerminals() {
        for one in ["com.apple.Terminal", "com.mitchellh.ghostty", "dev.warp.Warp-Stable"] {
            XCTAssertTrue(AppRules.isTerminal(one))
            XCTAssertTrue(AppRules.isOffLimits(one))
        }
        XCTAssertFalse(AppRules.isTerminal("com.apple.Notes"))
        XCTAssertTrue(AppRules.isOffLimits("com.apple.keychainaccess"))
        XCTAssertEqual(DictatedText.clean("rm this\nthat"), "rm this that")
    }
}

/// As the recognizer writes it, which likes to end a sentence where someone changes their mind.
final class CorrectionTests: XCTestCase {
    func testHeardAsSentences() {
        for (heard, meant) in [
            ("Um, please send the notes to Ana at 5. No, 6.", "Please send the notes to Ana at 6."),
            ("Let's meet on Monday. No, wait, Tuesday.", "Let's meet on Tuesday."),
            ("Let's meet on Monday. Sorry, Tuesday.", "Let's meet on Tuesday."),
            ("Please tell Rowan. I mean, Ana.", "Please tell Ana."),
            ("Come at 5 p.m., no, 6 p.m. tomorrow.", "Come at 6 p.m. tomorrow."),
            ("Come at 5 p.m. No, 6 p.m.", "Come at 6 p.m."),
            ("Come at 5 PM, no, 6.", "Come at 6 PM."),
            ("Come at 5 p.m., no, 6.", "Come at 6 p.m."),
            ("Can you send it by 5? No, six.", "Can you send it by six?"),
            ("Let's meet on Monday. Uh, no, Tuesday at noon.", "Let's meet on Tuesday at noon."),
            ("Let's meet on Monday. Ah, no, Tuesday at noon.", "Let's meet on Tuesday at noon."),
            ("Send it to the uh to the design team.", "Send it to the design team."),
            ("I think, uh, I think we should go.", "I think we should go."),
            ("The price is $40, no, $45.", "The price is $45."),
            ("Can we move it to Thursday, actually Wednesday?", "Can we move it to Wednesday?"),
            ("Can we move it to Thursday? Actually Wednesday?", "Can we move it to Wednesday?"),
            ("It costs five dollars, no, six dollars.", "It costs six dollars."),
        ] { XCTAssertEqual(DictatedText.tidy(heard), meant) }
        for heard in ["I have 5. No, 6 would be too many.", "Is it Sam? No, Dan.", "I went to school. No, to be honest, I didn't.", "We were there in May. Sorry, I forgot to say.", "I met Sam. Sorry, Dan.",
                      "It is 5 p.m. No, I have no time.", "There are 5 cars. No, 6 people came.", "I like it. No, really.", "That was Monday. No, I was away.", "Ah, I see.", "Oh no, it broke.", "I was free Monday, actually Tuesday works too.", "We left at five, no later.", "Is it 5? No, it isn't.",
                      "I said no, no way.", "Come Monday. Actually I can't."] { XCTAssertEqual(DictatedText.tidy(heard), heard) }
    }
}
