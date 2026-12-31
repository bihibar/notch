import Foundation

/// An answer that's drawn instead of written. Every line is one piece, `name: this | that`, so it can be shown while it's still arriving,
/// and any model can write it. A line that makes no sense is text; nothing is ever an error.
public struct Drawing: Equatable, Sendable {
    public struct Point: Equatable, Sendable { public var label: String, value: Double, text: String }
    public struct Stat: Equatable, Sendable { public var value: String, label: String, change: String }
    public struct Row: Equatable, Sendable { public var title: String, detail: String, end: String }
    public struct Check: Equatable, Sendable { public var title: String, isDone: Bool }
    /// A symbol by its everyday name, such as "sun".
    public struct Day: Equatable, Sendable { public var name: String, symbol: String?, value: String, low: String }
    public struct Swatch: Equatable, Sendable { public var hex: UInt32, name: String }
    public enum Tone: Equatable, Sendable { case info, good, warning, bad }

    public enum Piece: Equatable, Sendable {
        case title(String)
        case text(String)
        /// Side by side.
        case stats([Stat])
        case bars([Point])
        case line([Point])
        /// Parts of a whole.
        case share([Point])
        /// Longest first or not, one under the other, for longer names.
        case rank([Point])
        /// Up to three circles, each from 0 to 1.
        case rings([Point])
        /// From 0 to 1.
        case progress(Double, label: String)
        /// `now` is the one it's at. Those before it are done.
        case steps([String], now: Int)
        /// From one to the next, without being anywhere.
        case path([String])
        case rows([Row])
        case list([String], isNumbered: Bool)
        case checks([Check])
        /// When, what, and where or with whom.
        case events([Row])
        case people([Row])
        /// The first line has the names of the columns.
        case table([[String]])
        case icon(String, value: String, label: String)
        case days([Day])
        case score([Point])
        case stars(Double, label: String)
        case countdown(Date, label: String)
        case quote(String, by: String)
        case note(String, Tone)
        case code(String)
        case link(String, URL)
        case colors([Swatch])
        case tags([String])
        case keys([String], label: String)
        case split
        /// Something to pick, by clicking or by saying it.
        case choices([String])
        case everyday(Everyday)
    }

    public private(set) var pieces: [Piece] = []
    /// What's being made right now, in words, while more is on its way.
    public private(set) var next: String?

    /// Everything a model has to know.
    public static let guide = """
    One line per piece, name first. These are examples of the form: never reuse their names, times or numbers.
    \(basics)
    Everyday pieces come first, before a title, list, table or sentence. A word's meaning is word, a phrase in another language translate, the time elsewhere clock (it shows the time by itself), a sum math, how long a night is sleep, \
    calories nutrition, a text to someone message, something to watch or hear film or song, a day date, a decision or pros and cons pro and con, a quiz card:
    \(Everyday.guide)
    The first table line names its columns. The * marks the current step. Repeat a line's name to add more to it. At most 5 different pieces, 3 stats or rings, 7 bars, 7 lines of a kind, and 3 words in a table cell or a pick. \
    Totals, tips and time asleep are worked out for you. Write how to do or cook something as lines that start with 1., 2. and so on. Offer a pick only for a real decision. Only true numbers, never made up. Don't repeat a piece in words.
    """

    static let basics = """
    title: Release 2.4
    stat: 31 h | Focus time | +12%
    bars: Mon 4 | Tue 7 | Wed 5
    line: Jan 20 | Feb 26 | Mar 41
    share: Rent 1200 | Food 400 | Fun 150
    rank: Swift 62% | Python 24%
    ring: 72% | Battery
    progress: 72% | Uploading
    steps: Build | Tests | *Review | Ship
    path: Oslo | Berlin | Rome
    row: Import | atlas | 2 min left
    list: Milk | Eggs | Bread
    todo: Call the bank
    done: Pay rent
    event: 10:30 | Design review | with Rowan
    person: Ana Ruiz | Design lead
    table: Plan | Basic | Pro
    table: Price | $10 | $25
    icon: sun | 24° | Sunny in Lisbon
    day: Mon | rain | 18° | 11°
    score: Reds 2 | Blues 1
    stars: 4.5 | Dune
    until: 2027-01-01 00:00 | New year
    quote: Stay hungry. | Stewart Brand
    good: All tests passed
    warning: The disk is almost full
    code: git pull --rebase
    link: Apple | https://apple.com
    color: #0A84FF | Blue
    tags: swift | macos
    keys: cmd shift 4 | Screenshot
    pick: Ship now | Wait until Monday
    text: One short sentence.
    """

    /// `isComplete` is false while more is on its way. A line is held back until it's whole, and so is a group that could still get more of its
    /// kind. Only a sentence is shown as it's written. Apart from that, what's shown never changes.
    public init(_ source: String, isComplete: Bool = true) {
        // Swift takes a Windows line ending for one character of its own.
        var lines = source.split(omittingEmptySubsequences: false) { $0 == "\n" || $0 == "\r\n" }.map(String.init)
        let last = isComplete ? nil : lines.popLast()
        for line in lines { add(line) }
        if let last { end(last) }
    }

    /// The line that's still being written.
    private mutating func end(_ last: String) {
        let start = last.trimmingCharacters(in: .whitespaces)
        if let first = start.split(separator: " ").first, start.contains(" "), first.first?.isLetter == true, !first.contains(":") {
            // The end of it may be half a word, but it's in the right place.
            write(start.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: ""))
            return
        }
        next = start.contains(":") ? Self.making(String(start.prefix { $0 != ":" }).lowercased()) : nil
        guard let group = pieces.last, group.canGrow else { return }
        pieces.removeLast()
        if next == nil { next = group.making }
    }

    /// Everything up to the last whole line, and more of the same answer to add to it.
    private init(whole: Drawing, rest: Substring, isComplete: Bool) {
        self = whole
        if isComplete { add(String(rest)) } else { end(String(rest)) }
    }

    /// Reads an answer while it's written. A line that's whole never changes any more, so only what's new is read.
    public struct Reader: Sendable {
        private var source = "", read = 0, whole = Drawing("")
        private var last: (isComplete: Bool, drawing: Drawing)?
        public init() {}

        public mutating func drawing(of text: String, isComplete: Bool) -> Drawing {
            if let last, last.isComplete == isComplete, text == source { return last.drawing }
            if !text.utf8.starts(with: source.utf8.prefix(read)) { (read, whole) = (0, Drawing("")) }
            source = text
            var rest = text[text.utf8.index(text.startIndex, offsetBy: read)...]
            while let end = rest.utf8.firstIndex(of: 0x0A) {
                let line = rest[..<end]
                whole.add(String(line.utf8.last == 0x0D ? line.dropLast() : line))
                rest = rest[text.utf8.index(after: end)...]
            }
            read = text.utf8.distance(from: text.startIndex, to: rest.startIndex)
            let drawing = Drawing(whole: whole, rest: rest, isComplete: isComplete)
            last = (isComplete, drawing)
            return drawing
        }
    }

    private static func making(_ name: String) -> String? {
        switch name {
        case "bars", "line", "share", "rank", "chart", "graph": "Making a chart"
        case "table": "Making a table"
        case "stat", "ring", "progress", "score", "stars": "Adding the numbers"
        case "steps", "path": "Laying out the steps"
        case "row", "list", "todo", "done", "person": "Making a list"
        case "event", "day", "until": "Putting the times together"
        default: Everyday.making(name)
        }
    }

    private mutating func add(_ line: String) {
        var line = line.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "").trimmingCharacters(in: .whitespaces)
        // Habits of models: headings, fences and rules.
        if line.hasPrefix("#"), !line.hasPrefix("#:") { line = "title: " + line.drop { $0 == "#" || $0 == " " } }
        guard line.contains(where: { $0.isLetter || $0.isNumber }) || line.lowercased() == "split:" else { return }
        // And bullets, which are a list unless there's a piece behind them.
        for bullet in ["- ", "• ", "* "] where line.hasPrefix(bullet) {
            line = String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces)
            for (box, name) in [("[ ]", "todo"), ("[x]", "done"), ("[X]", "done")] where line.hasPrefix(box) { line = "\(name): " + line.dropFirst(3).trimmingCharacters(in: .whitespaces) }
            if !piece(line) { list([line], isNumbered: false) }
            return
        }
        if let number = line.range(of: #"^\d{1,2}[.)] "#, options: .regularExpression) {
            let rest = String(line[number.upperBound...])
            if !piece(rest) { list([rest], isNumbered: true) }
            return
        }
        if !piece(line) { write(line) }
    }

    /// False if the line isn't one of the pieces.
    private mutating func piece(_ line: String) -> Bool {
        guard let colon = line.firstIndex(of: ":") else { return false }
        let name = line[..<colon].lowercased().trimmingCharacters(in: .whitespaces), rest = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        var parts = rest.split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        while parts.last?.isEmpty == true { parts.removeLast() }
        if parts.first?.isEmpty == true, name != "table" { parts.removeFirst() }
        if name == "split" || name == "divider" { if !pieces.isEmpty { pieces.append(.split) }; return true }
        guard let first = parts.first else { return Self.names.contains(name) || Everyday.names.contains(name) }
        func part(_ index: Int) -> String { index < parts.count ? parts[index] : "" }
        let points = parts.compactMap(Self.point), pair = parts.joined(separator: " | ")

        switch name {
        case "title", "heading": pieces.append(.title(rest))
        case "text", "answer": write(rest)
        case "ignore": break
        case "stat", "stats", "number":
            let stat = Stat(value: first, label: part(1), change: part(2))
            if case .stats(let all) = pieces.last { if all.count < 4 { replace(.stats(all + [stat])) } } else { pieces.append(.stats([stat])) }
        case "bars", "bar", "chart", "line", "graph", "share", "pie", "rank", "ranking":
            // One number isn't a chart.
            guard points.count > 1 else { write(rest); return true }
            switch name {
            case "line", "graph": pieces.append(.line(points))
            case "share", "pie": pieces.append(points.contains { $0.value < 0 } || !points.contains { $0.value > 0 } ? .bars(points) : .share(Array(points.prefix(6))))
            case "rank", "ranking": pieces.append(.rank(Array(points.prefix(7))))
            default: pieces.append(.bars(points))
            }
        case "ring", "rings", "gauge":
            guard let index = parts.firstIndex(where: { Self.share($0) != nil }), let value = Self.share(parts[index]) else { write(rest); return true }
            let ring = Point(label: parts.enumerated().first { $0.offset != index }?.element ?? "", value: value, text: parts[index])
            if case .rings(let all) = pieces.last { if all.count < 4 { replace(.rings(all + [ring])) } } else { pieces.append(.rings([ring])) }
        case "progress":
            guard let value = parts.lazy.compactMap(Self.share).first else { write(rest); return true }
            pieces.append(.progress(value, label: parts.first { Self.share($0) == nil } ?? ""))
        case "steps", "step":
            let steps = parts.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "* ")) }
            // Without a current one it's how to do something. Long ones don't fit beside each other.
            guard let now = parts.firstIndex(where: { $0.hasPrefix("*") || $0.hasSuffix("*") }) else { list(steps, isNumbered: true); return true }
            if steps.count > 5 || steps.contains(where: { $0.count > 16 }) { pieces.append(.checks(steps.prefix(7).enumerated().map { Check(title: $0.element, isDone: $0.offset < now) })) } else { pieces.append(.steps(steps, now: now)) }
        case "path", "route", "flow":
            guard parts.count > 1 else { write(rest); return true }
            pieces.append(.path(Array(parts.prefix(5))))
        case "row", "rows", "item":
            let row = Row(title: first, detail: parts.count > 2 ? part(1) : "", end: parts.count > 2 ? part(2) : part(1))
            if case .rows(let all) = pieces.last { if all.count < 6 { replace(.rows(all + [row])) } } else { pieces.append(.rows([row])) }
        case "list": list(parts, isNumbered: false)
        case "todo", "done", "check":
            let new = parts.map { Check(title: $0, isDone: name != "todo") }
            if case .checks(let all) = pieces.last { replace(.checks(Array((all + new).prefix(7)))) } else { pieces.append(.checks(Array(new.prefix(7)))) }
        case "event", "events":
            let row = Row(title: part(1).isEmpty ? first : part(1), detail: part(2), end: part(1).isEmpty ? "" : first)
            if case .events(let all) = pieces.last { if all.count < 6 { replace(.events(all + [row])) } } else { pieces.append(.events([row])) }
        case "person", "people":
            let row = Row(title: first, detail: part(1), end: part(2))
            if case .people(let all) = pieces.last { if all.count < 5 { replace(.people(all + [row])) } } else { pieces.append(.people([row])) }
        case "table":
            if case .table(let all) = pieces.last {
                let count = all[0].count
                if all.count < 7 { replace(.table(all + [Array((parts + Array(repeating: "", count: count)).prefix(count))])) }
            } else { pieces.append(.table([Array(parts.prefix(4))])) }
        case "icon":
            guard let symbol = Self.symbol(first) else { pieces.append(.stats([Stat(value: part(1).isEmpty ? first : part(1), label: part(2), change: "")])); return true }
            pieces.append(.icon(symbol, value: part(1), label: part(2)))
        case "day", "days":
            guard parts.count > 1 else { write(rest); return true }
            let symbol = Self.symbol(part(1)), day = Day(name: first, symbol: symbol, value: symbol == nil ? part(1) : part(2), low: symbol == nil ? part(2) : part(3))
            if case .days(let all) = pieces.last { if all.count < 7 { replace(.days(all + [day])) } } else { pieces.append(.days([day])) }
        case "score":
            guard points.count == 2 else { return false }
            pieces.append(.score(points))
        case "stars", "rating":
            guard let value = parts.lazy.compactMap({ Double($0.split(separator: "/").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? "") }).first else { return false }
            pieces.append(.stars(min(5, max(0, value)), label: parts.first { $0.first?.isNumber != true } ?? ""))
        case "until", "countdown":
            guard let date = Self.date(first) else { return false }
            pieces.append(.countdown(date, label: part(1)))
        case "quote": pieces.append(.quote(first.trimmingCharacters(in: CharacterSet(charactersIn: "\"“”")), by: part(1)))
        case "good", "success": pieces.append(.note(pair, .good))
        case "warning", "warn", "careful": pieces.append(.note(pair, .warning))
        case "bad", "error", "problem": pieces.append(.note(pair, .bad))
        case "info", "note", "tip": pieces.append(.note(pair, .info))
        // Here a | is part of it.
        case "code", "command": pieces.append(.code(rest))
        case "link":
            guard let place = parts.first(where: { $0.contains(".") && !$0.contains(" ") }), let url = Self.url(place) else { return false }
            pieces.append(.link(parts.first { $0 != place } ?? url.host ?? place, url))
        case "color", "colors", "colour":
            let new = Self.swatches(parts)
            guard !new.isEmpty else { return false }
            if case .colors(let all) = pieces.last { replace(.colors(Array((all + new).prefix(6)))) } else { pieces.append(.colors(Array(new.prefix(6)))) }
        case "tags", "tag": pieces.append(.tags(Array(parts.filter { !$0.isEmpty }.prefix(8))))
        case "keys", "key", "shortcut":
            pieces.append(.keys(first.split { $0 == " " || $0 == "+" || $0 == "-" }.prefix(5).map { Self.key(String($0)) }, label: part(1)))
        case "pick", "choose", "choice", "choices", "options": pieces.append(.choices(Array(parts.filter { !$0.isEmpty }.prefix(3))))
        default:
            guard let new = Everyday(name, parts) else { return false }
            if case .everyday(let last) = pieces.last, let both = last.adding(new) { replace(.everyday(both)) } else { pieces.append(.everyday(new)) }
        }
        return true
    }

    private static let names: Set = ["title", "text", "answer", "ignore", "stat", "bars", "line", "share", "rank", "ring", "progress", "steps", "path", "row", "list", "todo", "done", "event", "person", "table",
                                     "icon", "day", "score", "stars", "until", "quote", "good", "warning", "bad", "info", "note", "code", "link", "color", "tags", "keys", "pick"]

    private mutating func replace(_ piece: Piece) { pieces[pieces.count - 1] = piece }

    private mutating func write(_ text: String) { pieces.append(.text(text)) }

    private mutating func list(_ items: [String], isNumbered: Bool) {
        let items = items.filter { !$0.isEmpty }
        if case .list(let all, isNumbered) = pieces.last { replace(.list(Array((all + items).prefix(8)), isNumbered: isNumbered)) } else if !items.isEmpty { pieces.append(.list(Array(items.prefix(8)), isNumbered: isNumbered)) }
    }

    /// "Mon 4", "Mon: 4 h" and "Q1 2026 $1,200" all have the number last.
    static func point(_ part: String) -> Point? {
        guard let found = part.range(of: #"[-+]?[$€£₹]?\d[\d,]*(\.\d+)?\s?(%|°|k|m|[a-zA-Z]{1,3})?$"#, options: .regularExpression) else { return nil }
        let text = part[found].trimmingCharacters(in: .whitespaces)
        guard var value = Double(text.filter { $0.isASCII && $0.isNumber || $0 == "." || $0 == "-" }) else { return nil }
        if text.lowercased().hasSuffix("k") { value *= 1000 }
        return Point(label: part[..<found.lowerBound].trimmingCharacters(in: CharacterSet(charactersIn: " :=-")), value: value, text: text)
    }

    /// "72%", "0.72" and "18/25".
    static func share(_ part: String) -> Double? {
        let sides = part.split(separator: "/").map { Double($0.trimmingCharacters(in: .whitespaces)) }
        if sides.count == 2, let some = sides[0], let all = sides[1], all > 0 { return min(1, max(0, some / all)) }
        guard let value = Double(part.replacingOccurrences(of: "%", with: "").trimmingCharacters(in: .whitespaces)), value.isFinite else { return nil }
        return min(1, max(0, part.contains("%") || value > 1 ? value / 100 : value))
    }

    /// Local time, written out in full. A time alone would mean another day tomorrow.
    static func date(_ part: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        for format in ["yyyy-MM-dd HH:mm", "yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: part) { return date }
        }
        return nil
    }

    /// Only pages on the web. Anything else could open an app.
    static func url(_ part: String) -> URL? {
        let text = part.contains("://") ? part : "https://" + part
        guard let url = URL(string: text), ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host?.contains(".") == true, url.user == nil else { return nil }
        return url
    }

    private static func swatches(_ parts: [String]) -> [Swatch] {
        var result: [Swatch] = []
        for part in parts {
            let digits = part.hasPrefix("#") ? String(part.dropFirst()) : ""
            if digits.count == 6, let hex = UInt32(digits, radix: 16) { result.append(Swatch(hex: hex, name: "")) } else if !result.isEmpty, result[result.count - 1].name.isEmpty { result[result.count - 1].name = part }
        }
        return result
    }

    private static func key(_ name: String) -> String {
        ["cmd": "⌘", "command": "⌘", "shift": "⇧", "opt": "⌥", "option": "⌥", "alt": "⌥", "ctrl": "⌃", "control": "⌃", "return": "↩", "enter": "↩", "esc": "esc", "escape": "esc", "tab": "⇥", "space": "space",
         "delete": "⌫", "backspace": "⌫", "up": "↑", "down": "↓", "left": "←", "right": "→", "fn": "fn", "globe": "fn"][name.lowercased()] ?? name.uppercased()
    }

    /// Apple's symbols by the words people use.
    static func symbol(_ name: String) -> String? {
        let words = name.lowercased().split { !$0.isLetter }.map(String.init)
        for word in words + words.filter({ $0.hasSuffix("y") }).map({ String($0.dropLast()) }) { if let symbol = symbols[word] { return symbol } }
        return nil
    }

    private static let symbols = [
        "sun": "sun.max.fill", "sunny": "sun.max.fill", "clear": "sun.max.fill", "moon": "moon.fill", "night": "moon.stars.fill", "cloud": "cloud.fill", "clouds": "cloud.fill", "overcast": "cloud.fill",
        "partly": "cloud.sun.fill", "cloudynight": "cloud.moon.fill", "rain": "cloud.rain.fill", "drizzle": "cloud.drizzle.fill", "shower": "cloud.rain.fill", "showers": "cloud.rain.fill", "storm": "cloud.bolt.rain.fill", "thunder": "cloud.bolt.fill",
        "snow": "snowflake", "wind": "wind", "fog": "cloud.fog.fill", "mist": "cloud.fog.fill", "haze": "sun.haze.fill",
        "plane": "airplane", "flight": "airplane", "train": "tram.fill", "bus": "bus.fill", "car": "car.fill", "walk": "figure.walk", "run": "figure.run", "bike": "bicycle", "boat": "ferry.fill", "hotel": "bed.double.fill",
        "sleep": "bed.double.fill", "food": "fork.knife", "coffee": "cup.and.saucer.fill", "home": "house.fill", "work": "briefcase.fill", "office": "building.2.fill", "school": "graduationcap.fill", "music": "music.note",
        "film": "film.fill", "movie": "film.fill", "book": "book.fill", "game": "gamecontroller.fill", "money": "dollarsign.circle.fill", "card": "creditcard.fill", "cart": "cart.fill", "shopping": "cart.fill",
        "health": "heart.fill", "heart": "heart.fill", "phone": "phone.fill", "call": "phone.fill", "mail": "envelope.fill", "message": "message.fill", "calendar": "calendar", "clock": "clock.fill", "alarm": "alarm.fill",
        "timer": "timer", "pin": "mappin.and.ellipse", "map": "map.fill", "star": "star.fill", "bolt": "bolt.fill", "battery": "battery.75percent", "fire": "flame.fill", "leaf": "leaf.fill", "water": "drop.fill",
        "globe": "globe", "wifi": "wifi", "lock": "lock.fill", "key": "key.fill", "gift": "gift.fill", "party": "party.popper.fill", "gear": "gearshape.fill", "tool": "wrench.and.screwdriver.fill", "bug": "ladybug.fill",
        "code": "chevron.left.forwardslash.chevron.right", "folder": "folder.fill", "file": "doc.fill", "photo": "photo.fill", "camera": "camera.fill", "check": "checkmark.circle.fill", "warning": "exclamationmark.triangle.fill",
        "idea": "lightbulb.fill", "dog": "dog.fill", "cat": "cat.fill", "person": "person.fill", "people": "person.2.fill", "chart": "chart.bar.fill", "computer": "laptopcomputer", "mac": "laptopcomputer", "disk": "internaldrive.fill",
        "memory": "memorychip.fill", "trophy": "trophy.fill", "ball": "soccerball",
    ]
}

extension Drawing {
    /// One thing to take in at a glance, which belongs in the middle. As soon as something in it is read line by line, all of it starts at the left.
    public var isStatement: Bool {
        pieces.allSatisfy {
            switch $0 {
            case .text, .title, .icon, .stars, .countdown, .quote, .score, .keys, .rings, .choices, .link, .code, .note: true
            case .stats(let all): all.count == 1
            case .everyday(let piece): piece.isStatement
            default: false
            }
        }
    }
}

extension Drawing.Piece {
    /// The next line may add to it.
    var canGrow: Bool {
        switch self {
        case .stats, .rings, .rows, .list, .checks, .events, .people, .table, .days, .colors: true
        case .everyday(let piece): piece.canGrow
        default: false
        }
    }

    var making: String {
        switch self {
        case .table: "Making a table"
        case .stats, .rings: "Adding the numbers"
        case .events, .days: "Putting the times together"
        case .colors: "Picking the colors"
        case .everyday(let piece): piece.making
        default: "Making a list"
        }
    }
}
