import Foundation

/// What the call helper heard on both sides. Times are seconds from the start of the call.
public struct CallHearing: Codable, Equatable, Sendable {
    public struct Word: Codable, Equatable, Sendable {
        public var text: String
        public var start: Double
        public var end: Double
        public init(_ text: String, _ start: Double, _ end: Double) { (self.text, self.start, self.end) = (text, start, end) }
    }

    /// One voice, talking without a break. `speaker` only tells voices apart.
    public struct Turn: Codable, Equatable, Sendable {
        public var speaker: String
        public var start: Double
        public var end: Double
        public init(_ speaker: String, _ start: Double, _ end: Double) { (self.speaker, self.start, self.end) = (speaker, start, end) }
    }

    public var mine: [Word]
    public var theirs: [Word]
    public var turns: [Turn]

    public init(mine: [Word], theirs: [Word], turns: [Turn] = []) { (self.mine, self.theirs, self.turns) = (mine, theirs, turns) }

    /// A word before a silence is reported as lasting until the next one, so no word is longer than it takes to say.
    private static func said(_ words: [Word]) -> [Word] {
        words.map { Word($0.text, $0.start, min($0.end, $0.start + 0.3 + 0.08 * Double($0.text.count))) }
    }

    /// Who said what, in order. `names` gives the voices that are known a name.
    public func lines(start: Date, names: [String: String] = [:]) -> [CallTranscript.Line] {
        var labels = names, unnamed = 0
        let voices = Set(turns.map(\.speaker))
        for turn in turns.sorted(by: { $0.start < $1.start }) where labels[turn.speaker] == nil {
            unnamed += 1
            labels[turn.speaker] = voices.count == 1 ? CallTranscript.other : "Speaker \(unnamed)"
        }
        func line(_ words: [Word], _ speaker: String?) -> CallTranscript.Line {
            .init(speaker: speaker, text: words.map(\.text).joined(separator: " "),
                  start: start.addingTimeInterval(words[0].start), end: start.addingTimeInterval(words[words.count - 1].end))
        }
        let others = Self.runs(Self.said(theirs).map { ($0, voice(of: $0)) }).map { line($0.words, $0.voice.flatMap { labels[$0] } ?? CallTranscript.other) }
        let own = Self.runs(withoutEcho().map { ($0, nil) }).map { line($0.words, nil) }
        return (own + others).sorted { $0.start < $1.start }
    }

    private func voice(of word: Word) -> String? {
        let middle = (word.start + word.end) / 2
        func distance(_ turn: Turn) -> Double { max(0, turn.start - middle, middle - turn.end) }
        guard let turn = turns.min(by: { distance($0) < distance($1) }), distance(turn) < 1.5 else { return nil }
        return turn.speaker
    }

    /// Words by one voice without a long silence.
    private static func runs(_ words: [(word: Word, voice: String?)]) -> [(words: [Word], voice: String?)] {
        var result: [(words: [Word], voice: String?)] = []
        for (word, voice) in words {
            if let last = result.last, last.voice == voice, word.start - last.words[last.words.count - 1].end < 1.5 {
                result[result.count - 1].words.append(word)
            } else { result.append(([word], voice)) }
        }
        // Voices are told apart to about a second. The next one starts at the pause nearest to where it seemed to, not in the middle of a sentence.
        for index in result.indices.dropFirst() {
            let words = result[index - 1].words + result[index].words, seam = result[index - 1].words.count
            func pause(_ at: Int) -> Double {
                let before = words[at - 1], gap = words[at].start - before.end
                return gap + (before.text.last.map { ".?!".contains($0) } == true ? 0.5 : 0) - 0.15 * Double(abs(at - seam))
            }
            let places = (max(1, seam - 3)...min(words.count - 1, seam + 3)).filter { abs(words[$0].start - words[seam].start) < 1.5 }
            guard let best = places.max(by: { pause($0) < pause($1) }), pause(best) > pause(seam) + 0.2 else { continue }
            result[index - 1].words = Array(words[..<best])
            result[index].words = Array(words[best...])
        }
        return result
    }

    /// Without headphones the microphone hears the other side too, a little worse. While they talk, what sounds like their words is theirs.
    func withoutEcho() -> [Word] {
        let mine = Self.said(mine), theirs = Self.said(theirs)
        var spans: [(start: Double, end: Double)] = []
        for word in theirs {
            if let last = spans.last, word.start - last.end < 0.8 { spans[spans.count - 1].end = max(last.end, word.end) } else { spans.append((word.start, word.end)) }
        }
        func span(_ word: Word) -> Int? {
            let middle = (word.start + word.end) / 2
            return spans.firstIndex { middle > $0.start - 0.25 && middle < $0.end + 0.25 }
        }
        // In order, and each of their words is heard only once: the user may say the same word right after.
        var echoes: [Double: Double] = [:], next = 0
        for word in mine {
            // Only those said at about the same time, or an hour's call would be gone through again for each word.
            while next < theirs.count, theirs[next].start <= word.start - 0.9 { next += 1 }
            if let match = theirs[next...].prefix(while: { $0.start < word.start + 0.9 }).firstIndex(where: { abs($0.start - word.start) < 0.9 && Likeness.of($0.text, word.text) >= 0.6 }) {
                echoes[word.start] = Likeness.of(theirs[match].text, word.text)
                next = match + 1
            }
        }
        func isTheirs(_ word: Word) -> Bool { echoes[word.start] != nil }
        var groups: [(isOver: Bool, words: [Word])] = [], last: Int??
        for word in mine {
            let place = span(word)
            if let last, last == place { groups[groups.count - 1].words.append(word) } else { groups.append((place != nil, [word])) }
            last = .some(place)
        }
        var kept: [Word] = []
        for (index, group) in groups.enumerated() {
            guard group.isOver else { kept += group.words; continue }
            // Both talking at once: only the words that aren't theirs stay, if they're most of it, or the start or end of a sentence of the user's.
            let own = group.words.filter { !isTheirs($0) }
            if own.count >= 3, Double(own.count) >= 0.6 * Double(group.words.count) {
                // Among the user's own words, one that only resembles theirs is the user's too.
                kept += group.words.filter { echoes[$0.start] ?? 0 < 0.9 }
                continue
            }
            let before = index > 0 && !groups[index - 1].isOver ? groups[index - 1].words.last : nil
            let after = index + 1 < groups.count && !groups[index + 1].isOver ? groups[index + 1].words.first : nil
            var from = group.words.startIndex, to = group.words.endIndex, end = before?.end, start = after?.start
            while from < to, let previous = end, group.words[from].start - previous < 0.4, !isTheirs(group.words[from]) { kept.append(group.words[from]); end = group.words[from].end; from += 1 }
            var tail: [Word] = []
            while from < to, let next = start, next - group.words[to - 1].end < 0.4, !isTheirs(group.words[to - 1]) { to -= 1; tail.insert(group.words[to], at: 0); start = group.words[to].start }
            kept += tail
        }
        return kept
    }
}

/// Matches voices to the names a call app shows while people talk.
public struct SpeakerNames: Equatable, Sendable {
    /// At `time`, the app showed these people as talking.
    public struct Sighting: Equatable, Sendable {
        public var time: Double
        public var names: [String]
        public init(_ time: Double, _ names: [String]) { (self.time, self.names) = (time, names) }
    }

    /// Everyone on the call except the user, as far as the app shows.
    public private(set) var people: [String] = []
    public private(set) var sightings: [Sighting] = []
    public var marks = TileMarks()

    public init() {}

    /// With who was marked as talking, once it's known what the mark is. What the app says in words counts first.
    public func learned(theirs: [CallHearing.Word], mine: [CallHearing.Word]) -> SpeakerNames {
        guard sightings.count < 3, !marks.isEmpty else { return self }
        var copy = self
        for sighting in marks.sightings(theirs: theirs, mine: mine) { copy.add(sighting) }
        return copy
    }

    public mutating func add(people new: [String]) {
        for name in new where !people.contains(name) { people.append(name) }
    }

    public mutating func add(_ sighting: Sighting) {
        add(people: sighting.names)
        sightings.append(sighting)
    }

    /// Whether it's known who talked without comparing voices.
    public var isClear: Bool { people.count == 1 || sightings.count >= 6 }

    /// Who seemed to talk when, without telling voices apart. Good enough while the call goes on.
    public var glimpses: [CallHearing.Turn] {
        if people.count == 1 { return [.init(people[0], 0, .greatestFiniteMagnitude)] }
        // The app shows it a little late.
        return sightings.compactMap { $0.names.count == 1 ? .init($0.names[0], $0.time - 1.2, $0.time - 0.2) : nil }
    }

    /// The turns, with those the app showed as someone else's given to that person's voice. Voices can be mixed up when a turn is short.
    public func corrected(_ turns: [CallHearing.Turn]) -> [CallHearing.Turn] {
        let voices = Dictionary(names(for: turns).map { ($1, $0) }) { first, _ in first }
        return turns.map { turn in
            let shown = sightings.filter { $0.time - 0.4 >= turn.start && $0.time - 0.4 <= turn.end }
            guard shown.count >= 2, let name = shown[0].names.first, shown.allSatisfy({ $0.names == [name] }), let voice = voices[name] else { return turn }
            var turn = turn
            turn.speaker = voice
            return turn
        }
    }

    /// A wrong name is worse than none, so a voice only gets one that was shown during much of its talking, and no name goes to two.
    public func names(for turns: [CallHearing.Turn]) -> [String: String] {
        let voices = Set(turns.map(\.speaker))
        // One person can sound like two, on a bad line or from across the room. If the app shows who talks, that decides instead:
        // someone it hasn't listed may be there too.
        if people.count == 1, sightings.isEmpty || voices.count == 1 { return Dictionary(uniqueKeysWithValues: voices.map { ($0, people[0]) }) }
        var seen: [String: [String: Double]] = [:], total: [String: Double] = [:]
        for sighting in sightings {
            // The app shows it a little late.
            let time = sighting.time - 0.4
            guard let turn = turns.first(where: { time >= $0.start && time <= $0.end }) else { continue }
            total[turn.speaker, default: 0] += 1
            for name in sighting.names { seen[turn.speaker, default: [:]][name, default: 0] += 1 / Double(sighting.names.count) }
        }
        let pairs = seen.flatMap { voice, names in names.map { (voice: voice, name: $0.key, count: $0.value) } }
            .sorted { ($0.count, $1.name) > ($1.count, $0.name) }
        var result: [String: String] = [:]
        for pair in pairs where pair.count >= 3 && pair.count >= 0.5 * total[pair.voice, default: 0] {
            if result[pair.voice] == nil, !result.values.contains(pair.name) { result[pair.voice] = pair.name }
        }
        // Everyone else has a name, so the last voice is the last person.
        let voicesLeft = voices.filter { result[$0] == nil }, peopleLeft = people.filter { !result.values.contains($0) }
        if voices.count == people.count, voicesLeft.count == 1, peopleLeft.count == 1 { result[voicesLeft.first!] = peopleLeft[0] }
        return result
    }
}

/// How alike two words are, from 0 to 1, by spelling and by sound.
public enum Likeness {
    public static func of(_ a: String, _ b: String) -> Double {
        let a = plain(a), b = plain(b)
        if a.isEmpty || b.isEmpty { return 0 }
        if a == b { return 1 }
        return (ratio(a, b) + ratio(sound(a), sound(b))) / 2
    }

    static func plain(_ text: String) -> [Character] { Array(text.lowercased().filter { $0.isLetter || $0.isNumber }) }

    /// Letters that sound the same become the same one, and vowels after the first letter hardly matter.
    static func sound(_ word: [Character]) -> [Character] {
        var result: [Character] = []
        for (index, letter) in word.enumerated() {
            let next = index + 1 < word.count ? word[index + 1] : " "
            let new: Character
            switch letter {
            case "c": new = "eiy".contains(next) ? "s" : "k"
            case "q", "g": new = "k"
            case "z", "x": new = "s"
            case "d": new = "t"
            case "b": new = "p"
            case "v": new = "f"
            case "a", "e", "i", "o", "u", "y", "h", "w": if index > 0 { continue }; new = "a"
            default: new = letter
            }
            if result.last != new { result.append(new) }
        }
        return result
    }

    private static func ratio(_ a: [Character], _ b: [Character]) -> Double {
        if a.isEmpty || b.isEmpty { return a.count == b.count ? 1 : 0 }
        var row = Array(0...b.count)
        for i in 1...a.count {
            var corner = row[0]
            row[0] = i
            for j in 1...b.count {
                let new = min(row[j] + 1, row[j - 1] + 1, corner + (a[i - 1] == b[j - 1] ? 0 : 1))
                (corner, row[j]) = (row[j], new)
            }
        }
        return 1 - Double(row[b.count]) / Double(max(a.count, b.count))
    }
}

/// Finds words that were probably meant to be a name or term the user works with.
public enum Jargon {
    public struct Doubt: Equatable, Sendable {
        public var line: Int
        public var heard: String
        public var term: String
        public var score: Double
        /// Not a word at all and close to the name. Otherwise it's for a model to say, from the sentence.
        public var isCertain: Bool
    }

    public static func doubts(in lines: [String], terms: [String], limit: Int = 60, isWord: (String) -> Bool) -> [Doubt] {
        let terms = terms.map { (text: $0, length: Likeness.plain($0).count) }.filter { $0.length >= 4 }
        let known = Set(terms.map { String(Likeness.plain($0.text)) })
        var result: [Doubt] = []
        for (number, line) in lines.enumerated() {
            let words = line.split(separator: " ").map { trimmed(String($0)) }
            var index = 0
            while index < words.count {
                var best: (doubt: Doubt, length: Int)?
                for length in 1...3 where index + length <= words.count {
                    let parts = words[index..<index + length], heard = parts.joined(separator: " "), bare = Likeness.plain(heard)
                    if bare.count < 4 || known.contains(String(bare)) { continue }
                    if length > 1, parts.contains(where: { known.contains(String(Likeness.plain($0))) }) { continue }
                    let isOrdinary = parts.allSatisfy(isWord), isLower = heard == heard.lowercased()
                    // Names get a capital when they're heard as one, so ordinary words without one are just that.
                    if isOrdinary, isLower { continue }
                    for term in terms where abs(bare.count - term.length) <= 3 {
                        // Several words only for a name that was heard in pieces.
                        let score = Likeness.of(heard, term.text) - (length > 1 && !term.text.contains(" ") ? 0.1 : 0)
                        guard score >= (isOrdinary ? 0.66 : 0.55), score > best?.doubt.score ?? 0 else { continue }
                        best = (Doubt(line: number, heard: heard, term: term.text, score: score,
                                      isCertain: !isOrdinary && length == 1 && score >= (isLower ? 0.68 : 0.78)), length)
                    }
                }
                if let best { result.append(best.doubt) }
                index += best?.length ?? 1
            }
        }
        return Array(result.sorted { $0.score > $1.score }.prefix(limit))
    }

    /// Terms that were heard right get the spelling they have elsewhere.
    public static func spelled(_ line: String, terms: [String]) -> String {
        terms.filter { $0.count >= 4 }.reduce(line) { replace($1, with: $1, in: $0) }
    }

    /// Whole words only, whatever their capitals.
    public static func replace(_ heard: String, with term: String, in line: String) -> String {
        guard !heard.isEmpty, let pattern = try? NSRegularExpression(pattern: "(?<![\\p{L}\\p{N}])" + NSRegularExpression.escapedPattern(for: heard) + "(?![\\p{L}\\p{N}])",
                                                                     options: .caseInsensitive) else { return line }
        return pattern.stringByReplacingMatches(in: line, range: NSRange(line.startIndex..., in: line), withTemplate: NSRegularExpression.escapedTemplate(for: term))
    }

    private static func trimmed(_ text: String) -> String { text.trimmingCharacters(in: CharacterSet.punctuationCharacters.union(.whitespaces)) }
}

/// Finds people, and who is talking, in the descriptions call apps give their windows for screen readers.
public enum SpeakerLabels {
    public struct Found: Equatable, Sendable {
        public var people: [String] = []
        public var talking: [String] = []
    }

    private static func patterns(_ sources: [String]) -> [NSRegularExpression] { sources.compactMap { try? NSRegularExpression(pattern: $0, options: .caseInsensitive) } }

    private static let talking = patterns([
        #"^(?:talking|speaking|now speaking|active speaker): ?(.+)$"#,
        #"^(.+?) (?:is|are) (?:now )?(?:talking|speaking|presenting and speaking)\b"#,
        #"^([^,]+),.*\b(?:active speaker|is speaking|speaking now|currently speaking)\b"#,
        #"^([^,]+), speaking$"#,
    ])
    private static let present = patterns([
        // Zoom's tiles and list
        #"^([^,]+)(?: \([^)]*\))?, ?(?:computer audio|phone audio|telephone|no audio|audio (?:un)?muted)"#,
        // Meet's buttons for each person
        #"^(?:un)?pin (.+?) (?:to|from) your main screen"#, #"^mute (.+?)[’']s microphone"#, #"^more (?:options|actions) for (.+)$"#,
        #"^(.+?)[’']s? (?:microphone|camera|video) is (?:on|off|muted)"#,
        // Teams and Slack
        #"^([^,]+), (?:un)?muted\b"#, #"^([^,]+), (?:video|camera) is (?:on|off)"#,
    ])

    /// `user` is the user's own name. They're heard through the microphone, so they aren't one of the voices to name.
    public static func read(_ labels: [String], user: String) -> Found {
        var found = Found()
        func names(_ label: String, _ patterns: [NSRegularExpression]) -> [String] {
            for pattern in patterns {
                guard let match = pattern.firstMatch(in: label, range: NSRange(label.startIndex..., in: label)), let range = Range(match.range(at: 1), in: label) else { continue }
                return label[range].replacingOccurrences(of: " and ", with: ",").split(separator: ",").compactMap { name(String($0), user: user) }
            }
            return []
        }
        for label in labels where label.count < 160 && label.contains(" ") {
            for name in names(label, talking) where !found.talking.contains(name) { found.talking.append(name) }
            for name in names(label, present) where !found.people.contains(name) { found.people.append(name) }
        }
        for name in found.talking where !found.people.contains(name) { found.people.append(name) }
        return found
    }

    private static func name(_ text: String, user: String) -> String? {
        let isUser = text.range(of: #"\((?:me|you)\b|,? (?:me|you)\)"#, options: [.regularExpression, .caseInsensitive]) != nil
        let name = text.replacingOccurrences(of: #"\s*\([^)]*\)"#, with: "", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = name.lowercased()
        let notNames: Set = ["you", "me", "everyone", "nobody", "no one", "someone", "microphone", "camera", "video", "audio", "all", "participant", "your microphone", "call", "meeting"]
        guard !isUser, !CallTiles.isUser(name, user), (2...50).contains(name.count), name.contains(where: \.isLetter), !notNames.contains(lower), lower != user.lowercased(),
              name.split(separator: " ").count <= 5 else { return nil }
        return name
    }
}
