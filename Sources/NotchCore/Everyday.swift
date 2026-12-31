import Foundation

/// The pieces for what people talk about all day: the weather, getting somewhere, food, money, sleep, words, and what to do tonight.
/// They're written like any other piece, and what can be worked out from the rest is worked out here instead of by the model.
public enum Everyday: Equatable, Sendable {
    public struct Weather: Equatable, Sendable { public var place: String, symbol: String?, now: String, sky: String, high: String, low: String }
    /// One day's temperatures.
    public struct Span: Equatable, Sendable { public var name: String, symbol: String?, low: Double, high: Double }
    public struct Flight: Equatable, Sendable { public var from: String, leaves: String, to: String, lands: String, number: String, status: String }
    public struct Trip: Equatable, Sendable { public var from: String, to: String, time: String, detail: String, symbol: String }
    public struct Place: Equatable, Sendable { public var name: String, kind: String, stars: Double?, facts: [String] }
    public struct Parcel: Equatable, Sendable { public var title: String, status: String, arrives: String, step: Int, steps: Int }
    public struct Bill: Equatable, Sendable {
        public var title: String, sign: String, amount: Double, tip: Double, people: Int
        public var total: Double { amount * (1 + tip) }
        public var each: Double { total / Double(people) }
    }
    public struct Budget: Equatable, Sendable { public var name: String, sign: String, spent: Double, limit: Double }
    public struct Price: Equatable, Sendable { public var name: String, value: String, change: String, course: [Double] }
    public struct Meaning: Equatable, Sendable { public var word: String, kind: String, sound: String, meaning: String }
    public struct Translation: Equatable, Sendable { public var from: String, to: String, language: String, sound: String }
    public struct Work: Equatable, Sendable { public var title: String, symbol: String, facts: [String], stars: Double? }
    public struct Match: Equatable, Sendable {
        public var home: Drawing.Point, away: Drawing.Point, status: String, league: String
        public init(home: Drawing.Point, away: Drawing.Point, status: String = "", league: String = "") { (self.home, self.away, self.status, self.league) = (home, away, status, league) }
    }
    public struct Clock: Equatable, Sendable { public var name: String, zone: String }
    public struct Month: Equatable, Sendable { public var year: Int, month: Int, marked: [Int], label: String }
    public struct Group: Equatable, Sendable { public var name: String, items: [String] }

    case weather(Weather)
    /// Through the day. The last value is the chance of rain.
    case hours([Drawing.Day])
    case forecast([Span])
    /// In minutes from midnight.
    case sun(rise: Int, set: Int, zone: String)
    /// Where a number is between the lowest and the highest, from 0 to 1.
    case scale(Double, value: String, label: String, word: String)
    case flight(Flight)
    case trip(Trip)
    case places([Place])
    case parcel(Parcel)
    case recipe(String, facts: [String])
    /// How much, and of what.
    case ingredients([Drawing.Row])
    case nutrition(String, parts: [Drawing.Point])
    case sleep(from: Int, to: Int)
    case streak(String, label: String, days: [Bool])
    case math(String, result: String)
    /// The same amount in other units.
    case convert([String])
    case bill(Bill)
    case budget([Budget])
    case price(Price)
    case meaning(Meaning)
    case translation(Translation)
    case message(to: String, text: String)
    /// The answer is out of focus until it's clicked.
    case card(String, answer: String)
    case work(Work)
    case match(Match)
    case clocks([Clock])
    case date(Date, label: String)
    case month(Month)
    case weigh(pros: [String], cons: [String])
    case groups([Group])

    /// What a model has to know about them.
    public static let guide = """
    weather: Lisbon | sun | 24° | Sunny | 27° | 16°
    hour: 14:00 | rain | 18° | 40%
    forecast: Mon | rain | 11 | 18
    sun: 06:12 | 18:40 | Europe/Lisbon
    scale: 42 | 0-300 | Air quality | Good
    flight: OSL 09:15 | LIS 13:50 | TP 755 | On time, gate 4
    trip: Home | Airport | 24 min | 12 km | car
    place: Cafe Mira | Coffee | 4.6 | 350 m | Open until 22:00
    parcel: Headphones | Out for delivery | Today | 3/4
    recipe: Pancakes | 20 min | 4 servings
    ingredient: 200 g | Flour
    nutrition: 540 kcal | Protein 32 g | Carbs 60 g | Fat 18 g
    sleep: 02:20 | 08:45
    streak: 12 days | Running | 1 1 0 1 1 1 1
    math: 18% of 240 | 43.20
    convert: 5 miles | 8.05 km
    bill: Dinner | $96 | 20% tip | 4 people
    budget: Food | $320 | $400
    price: Apple | $228.40 | +1.2% | 221 224 223 228
    word: serendipity | noun | ser-en-DIP-i-tee | Finding good things by chance
    translate: Good morning | Bom dia | Portuguese | bohm DEE-ah
    message: Ana | Running late, there in ten.
    card: Capital of Peru? | Lima
    film: Its title | 2021 | 2 h 35 min
    match: Reds 2 | Blues 1 | 67' | Cup final
    clock: Lisbon | Europe/Lisbon
    date: 2027-03-14 | Mum's birthday
    month: 2027-03 | 5 14 22 | Days off
    pro: Cheaper
    con: Slower
    group: Fruit | Apples | Bananas
    """

    static let names: Set = ["weather", "hour", "hours", "forecast", "sun", "scale", "flight", "trip", "place", "parcel", "recipe", "ingredient", "ingredients", "nutrition", "sleep", "streak", "math", "convert", "bill",
                             "budget", "price", "word", "translate", "message", "card", "film", "show", "series", "song", "album", "podcast", "match", "clock", "date", "month", "pro", "pros", "con", "cons", "group"]

    /// Nil if the line isn't one of them, or says too little to be drawn.
    init?(_ name: String, _ parts: [String]) {
        func part(_ index: Int) -> String { index < parts.count ? parts[index] : "" }
        guard Self.names.contains(name), let first = parts.first else { return nil }
        let rest = parts.dropFirst().filter { !$0.isEmpty }
        switch name {
        case "weather":
            guard parts.count > 2 else { return nil }
            let symbol = Drawing.symbol(part(1)), after = symbol == nil && !part(1).contains(where: \.isNumber) ? 2 : symbol == nil ? 1 : 2
            guard part(after).contains(where: \.isNumber) else { return nil }
            self = .weather(Weather(place: first, symbol: symbol ?? Drawing.symbol(part(after + 1)), now: part(after), sky: part(after + 1), high: part(after + 2), low: part(after + 3)))
        case "hour", "hours":
            guard parts.count > 1 else { return nil }
            let symbol = Drawing.symbol(part(1)), next = symbol == nil && part(1).contains(where: \.isNumber) ? 1 : 2
            guard !part(next).isEmpty else { return nil }
            self = .hours([Drawing.Day(name: first, symbol: symbol, value: part(next), low: part(next + 1))])
        case "forecast":
            let numbers = parts.dropFirst().compactMap(Self.number)
            guard numbers.count == 2 else { return nil }
            self = .forecast([Span(name: first, symbol: Drawing.symbol(part(1)), low: min(numbers[0], numbers[1]), high: max(numbers[0], numbers[1]))])
        case "sun":
            guard let rise = Self.minutes(first), let set = Self.minutes(part(1)), rise < set else { return nil }
            self = .sun(rise: rise, set: set, zone: TimeZone(identifier: part(2)) == nil ? "" : part(2))
        case "scale":
            let ends = part(1).split { $0 == "-" || $0 == "–" }.compactMap { Self.number(String($0)) }
            guard let value = Self.number(first), ends.count == 2, ends[0] < ends[1] else { return nil }
            self = .scale(min(1, max(0, (value - ends[0]) / (ends[1] - ends[0]))), value: first, label: part(2), word: part(3))
        case "flight":
            let from = Self.stop(first), to = Self.stop(part(1))
            guard !from.place.isEmpty, !to.place.isEmpty else { return nil }
            self = .flight(Flight(from: from.place, leaves: from.time, to: to.place, lands: to.time, number: part(2), status: part(3)))
        case "trip":
            guard parts.count > 2 else { return nil }
            let how = parts.last.flatMap(Drawing.symbol)
            self = .trip(Trip(from: first, to: part(1), time: part(2), detail: parts.dropFirst(3).dropLast(how == nil || parts.count < 5 ? 0 : 1).joined(separator: ", "), symbol: how ?? "car.fill"))
        case "place":
            guard !rest.isEmpty else { return nil }
            let stars = rest.lazy.compactMap(Self.stars).first
            let facts = rest.filter { Self.stars($0) == nil }
            self = .places([Place(name: first, kind: facts.first ?? "", stars: stars, facts: Array(facts.dropFirst().prefix(2)))])
        case "parcel":
            guard !rest.isEmpty else { return nil }
            let way = rest.lazy.compactMap(Self.way).first
            let facts = rest.filter { Self.way($0) == nil }
            self = .parcel(Parcel(title: first, status: facts.first ?? "", arrives: facts.dropFirst().first ?? "", step: way?.0 ?? 0, steps: way?.1 ?? 0))
        case "recipe":
            guard !rest.isEmpty else { return nil }
            self = .recipe(first, facts: Array(rest.prefix(3)))
        case "ingredient", "ingredients":
            self = .ingredients([Drawing.Row(title: part(1).isEmpty ? first : part(1), detail: "", end: part(1).isEmpty ? "" : first)])
        case "nutrition":
            let points = rest.compactMap(Drawing.point).filter { $0.value >= 0 }
            guard points.count > 1 else { return nil }
            self = .nutrition(first, parts: Array(points.prefix(3)))
        case "sleep":
            guard let from = Self.minutes(first), let to = Self.minutes(part(1)), from != to else { return nil }
            self = .sleep(from: from, to: to)
        case "streak":
            let days = (parts.last ?? "").split(separator: " ")
            guard days.count > 1, days.allSatisfy({ $0 == "1" || $0 == "0" }) else { return nil }
            self = .streak(first, label: parts.count > 2 ? part(1) : "", days: days.suffix(7).map { $0 == "1" })
        case "math":
            guard let result = rest.last else { return nil }
            self = .math(first, result: result)
        case "convert":
            guard !rest.isEmpty else { return nil }
            self = .convert(Array(([first] + rest).prefix(4)))
        case "bill":
            let money = parts.lazy.compactMap(Self.money).first, tip = parts.first { $0.contains("%") }.flatMap(Self.number) ?? 0
            let people = parts.lazy.filter { Self.money($0) == nil && !$0.contains("%") }.compactMap(Self.number).first ?? 1
            guard let money, money.amount > 0, (0...100).contains(tip), (1...99).contains(people) else { return nil }
            self = .bill(Bill(title: Self.money(first) == nil ? first : "", sign: money.sign, amount: money.amount, tip: tip / 100, people: Int(people)))
        case "budget":
            guard let spent = Self.amount(part(1)), let limit = Self.amount(part(2)), limit.amount > 0, spent.amount >= 0 else { return nil }
            self = .budget([Budget(name: first, sign: limit.sign.isEmpty ? spent.sign : limit.sign, spent: spent.amount, limit: limit.amount)])
        case "price":
            guard part(1).contains(where: \.isNumber) else { return nil }
            let course = parts.count > 3 ? part(3).split(separator: " ").compactMap { Double($0.filter { $0.isNumber || $0 == "." || $0 == "-" }) } : []
            self = .price(Price(name: first, value: part(1), change: part(2), course: course.count > 2 ? Array(course.suffix(60)) : []))
        case "word":
            guard let meaning = rest.last else { return nil }
            self = .meaning(Meaning(word: first, kind: rest.count > 1 ? part(1) : "", sound: rest.count > 2 ? part(2) : "", meaning: meaning))
        case "translate":
            guard !rest.isEmpty else { return nil }
            self = .translation(Translation(from: first, to: part(1), language: part(2), sound: part(3)))
        case "message":
            guard !rest.isEmpty else { return nil }
            self = .message(to: first, text: rest.joined(separator: " | "))
        case "card":
            guard !rest.isEmpty else { return nil }
            self = .card(first, answer: rest.joined(separator: ", "))
        case "film", "show", "series", "song", "album", "podcast":
            guard !rest.isEmpty else { return nil }
            let symbol = name == "film" ? "film.fill" : name == "podcast" ? "mic.fill" : name == "song" || name == "album" ? "music.note" : "tv.fill"
            self = .work(Work(title: first, symbol: symbol, facts: Array(rest.filter { Self.stars($0) == nil }.prefix(3)), stars: rest.lazy.compactMap(Self.stars).first))
        case "match":
            guard let home = Drawing.point(first), let away = Drawing.point(part(1)), !home.label.isEmpty, !away.label.isEmpty else { return nil }
            self = .match(Match(home: home, away: away, status: part(2), league: part(3)))
        case "clock":
            guard TimeZone(identifier: part(1)) != nil else { return nil }
            self = .clocks([Clock(name: first, zone: part(1))])
        case "date":
            guard let date = Drawing.date(first) else { return nil }
            self = .date(date, label: part(1))
        case "month":
            let numbers = first.split(separator: "-").compactMap { Int($0) }
            guard numbers.count >= 2, (1900...2200).contains(numbers[0]), (1...12).contains(numbers[1]) else { return nil }
            self = .month(Month(year: numbers[0], month: numbers[1], marked: part(1).split { !$0.isNumber }.compactMap { Int($0) }.filter { (1...31).contains($0) }, label: part(2)))
        case "pro", "pros": self = .weigh(pros: Array(parts.prefix(4)), cons: [])
        case "con", "cons": self = .weigh(pros: [], cons: Array(parts.prefix(4)))
        case "group":
            guard !rest.isEmpty else { return nil }
            self = .groups([Group(name: first, items: Array(rest.prefix(6)))])
        default: return nil
        }
    }

    /// Both in one, if this is more of the same.
    func adding(_ more: Everyday) -> Everyday? {
        switch (self, more) {
        case (.hours(let all), .hours(let new)): .hours(Array((all + new).prefix(6)))
        case (.forecast(let all), .forecast(let new)): .forecast(Array((all + new).prefix(7)))
        case (.places(let all), .places(let new)): .places(Array((all + new).prefix(5)))
        case (.ingredients(let all), .ingredients(let new)): .ingredients(Array((all + new).prefix(14)))
        case (.budget(let all), .budget(let new)): .budget(Array((all + new).prefix(5)))
        case (.clocks(let all), .clocks(let new)): .clocks(Array((all + new).prefix(4)))
        case (.weigh(let pros, let cons), .weigh(let morePros, let moreCons)): .weigh(pros: Array((pros + morePros).prefix(4)), cons: Array((cons + moreCons).prefix(4)))
        case (.groups(let all), .groups(let new)): .groups(Array((all + new).prefix(6)))
        default: nil
        }
    }

    var canGrow: Bool { adding(self) != nil }

    /// Something to take in at a glance, which looks right in the middle.
    var isStatement: Bool {
        switch self {
        case .math, .convert, .date, .match: true
        default: false
        }
    }

    static func making(_ name: String) -> String? {
        switch name {
        case "weather", "hour", "forecast", "sun": "Looking at the sky"
        case "flight", "trip", "place", "parcel": "Finding the way"
        case "recipe", "ingredient", "group", "pro", "con": "Making a list"
        case "nutrition", "math", "convert", "bill", "budget", "price", "scale", "streak", "match": "Adding the numbers"
        case "sleep", "clock", "date", "month": "Putting the times together"
        case "message": "Writing it"
        default: nil
        }
    }

    var making: String {
        switch self {
        case .hours, .forecast: "Looking at the sky"
        case .places: "Finding the way"
        case .budget: "Adding the numbers"
        case .clocks: "Putting the times together"
        default: "Making a list"
        }
    }

    // MARK: Reading the parts

    /// The first number in it: 18 in "18°", 4 in "4 people".
    static func number(_ part: String) -> Double? {
        guard let found = part.range(of: #"-?\d[\d,]*(\.\d+)?"#, options: .regularExpression) else { return nil }
        return Double(part[found].filter { $0 != "," })
    }

    /// "$96", "96 €", "NPR 1,200" and "Rs 500". Not "4 people".
    static func money(_ part: String) -> (sign: String, amount: Double)? {
        guard let amount = number(part), !part.contains("%"), let found = part.range(of: #"\d[\d,]*(\.\d+)?"#, options: .regularExpression) else { return nil }
        let sign = (part[..<found.lowerBound] + part[found.upperBound...]).trimmingCharacters(in: .whitespaces)
        let isSign = !sign.isEmpty && (sign.allSatisfy { !$0.isLetter } || sign.count == 3 && sign == sign.uppercased() || ["Rs", "Rs.", "रू", "kr", "zł"].contains(sign))
        return isSign ? (sign, amount) : nil
    }

    private static func amount(_ part: String) -> (sign: String, amount: Double)? { money(part) ?? number(part).map { ("", $0) } }

    /// As much money, written the way it was: "$24.50", "NPR 300".
    public static func write(_ amount: Double, _ sign: String) -> String {
        let isWhole = abs(amount - amount.rounded()) < 0.005
        // By hand, because Linux's formatter keeps more digits than it's told to.
        let digits = String(format: isWhole ? "%.0f" : "%.2f", abs(amount)), whole = digits.prefix { $0 != "." }
        var grouped = ""
        for (index, digit) in whole.enumerated() {
            if index > 0, (whole.count - index) % 3 == 0 { grouped.append(",") }
            grouped.append(digit)
        }
        let number = (amount < 0 && digits.contains { $0 != "0" && $0 != "." } ? "-" : "") + grouped + String(digits.dropFirst(whole.count))
        return sign.isEmpty ? number : sign.count == 1 && sign.first?.isLetter == false ? sign + number : "\(sign) \(number)"
    }

    /// "23:30", "6:12 AM" and "7 pm", in minutes from midnight.
    static func minutes(_ part: String) -> Int? {
        let text = part.lowercased(), numbers = text.split { !$0.isNumber }.compactMap { Int($0) }
        guard var hour = numbers.first, text.contains(":") || text.contains("m") else { return nil }
        if text.contains("pm"), hour < 12 { hour += 12 }
        if text.contains("am"), hour == 12 { hour = 0 }
        let minute = text.contains(":") && numbers.count > 1 ? numbers[1] : 0
        return (0..<24).contains(hour) && (0..<60).contains(minute) ? hour * 60 + minute : nil
    }

    /// "OSL 09:15" is a place and a time.
    private static func stop(_ part: String) -> (place: String, time: String) {
        guard let found = part.range(of: #"\d{1,2}:\d{2}( ?[AaPp][Mm])?"#, options: .regularExpression) else { return (part, "") }
        return ((part[..<found.lowerBound] + part[found.upperBound...]).trimmingCharacters(in: .whitespaces), String(part[found]))
    }

    /// "4.6", "4.6/5" and "4.6 stars". A whole number could be anything.
    private static func stars(_ part: String) -> Double? {
        guard part.range(of: #"^[0-5]\.\d(/5| stars?)?$|^[0-5](/5| stars?)$"#, options: .regularExpression) != nil else { return nil }
        return number(part).map { min(5, $0) }
    }

    private static func way(_ part: String) -> (Int, Int)? {
        let sides = part.split(separator: "/").map { Int($0.trimmingCharacters(in: .whitespaces)) }
        guard sides.count == 2, let step = sides[0], let steps = sides[1], (2...6).contains(steps), (0...steps).contains(step) else { return nil }
        return (step, steps)
    }
}
