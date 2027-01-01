import Foundation

/// One key to dictate with: hold it and let go to finish, or press it twice to keep going and once more to finish.
public struct TalkKey {
    public enum Action: Equatable, Sendable {
        case start
        /// Stop, and use what was said.
        case finish
        /// Stop, and forget it: it was only a tap, or part of a shortcut.
        case cancel
    }

    private enum State: Equatable {
        case idle
        case held(since: TimeInterval)
        /// Let go after a tap. A second press within a moment keeps it on.
        case tapped(at: TimeInterval)
        case locked
        /// The press that ended it, until it's let go.
        case ending
    }

    /// Shorter than this is a tap.
    static let tap = 0.3
    /// The second press has to come this soon.
    public static let pause = 0.35
    private var state = State.idle

    public init() {}

    /// Held, or on until the next press.
    public var isOn: Bool { if case .held = state { return true } else { return isLocked } }

    /// Dictation goes on without the key being held.
    public var isLocked: Bool { state == .locked }

    public mutating func press(at time: TimeInterval) -> Action? {
        switch state {
        case .idle:
            state = .held(since: time)
            return .start
        case .tapped(let last):
            guard time - last <= Self.pause else { state = .held(since: time); return .start }
            state = .locked
            return nil
        case .locked:
            state = .ending
            return .finish
        case .held, .ending: return nil
        }
    }

    public mutating func release(at time: TimeInterval) -> Action? {
        switch state {
        case .held(let since):
            if time - since < Self.tap { state = .tapped(at: time); return nil }
            state = .idle
            return .finish
        case .ending:
            state = .idle
            return nil
        case .idle, .tapped, .locked: return nil
        }
    }

    /// Call `pause` after a release: a lone tap is over then.
    public mutating func settle(at time: TimeInterval) -> Action? {
        guard case .tapped(let last) = state, time - last >= Self.pause else { return nil }
        state = .idle
        return .cancel
    }

    /// Another key went down. With the key held, that's a shortcut such as Fn-Delete, not dictation.
    public mutating func otherKey() -> Action? {
        guard case .held = state else { return nil }
        state = .ending
        return .cancel
    }

    /// Ended some other way, such as Escape. A key that's still down has to come up first.
    public mutating func reset(unlessDown: Bool = false) {
        if unlessDown, state == .ending { return }
        if unlessDown, case .held = state { state = .ending } else { state = .idle }
    }
}

/// What was said, as it's typed.
public enum DictatedText {
    public static func clean(_ text: String) -> String { text.split(whereSeparator: \.isWhitespace).joined(separator: " ") }

    /// The way someone would have typed it: without the sounds of thinking, the stumbles and what was taken back, with the line breaks that were asked for, and names as they're written.
    /// Nothing is added or reworded, and whatever might have been meant as it was said stays.
    /// Only English is known well enough to take words out of.
    public static func tidy(_ text: String, language: String = "en", names: [String] = []) -> String {
        var words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        if language == "en" { words = withList(withMarks(withoutRepeats(corrected(withoutFillers(words))))) }
        words = named(words, names)
        let tidy = withoutLoneStop(language == "en" ? withLines(words) : words.joined(separator: " "))
        // Someone who only said "um" gets that.
        return tidy.isEmpty ? clean(text) : tidy
    }

    /// A word without the punctuation after it, and that punctuation.
    static func parts(_ word: String) -> (word: Substring, mark: Substring) {
        let end = word.lastIndex { !".,!?;:".contains($0) }.map(word.index(after:)) ?? word.startIndex
        return (word[..<end], word[end...])
    }

    private static func endsSentence(_ word: String?) -> Bool { word.map { $0.last.map(".?!".contains) == true } ?? true }

    private static func capitalized(_ word: String) -> String { word.prefix(1).uppercased() + word.dropFirst() }

    /// For comparing: "I’m" is "i'm".
    private static func plain(_ word: some StringProtocol) -> String { word.lowercased().replacingOccurrences(of: "’", with: "'") }

    /// "Um, I think, uh, we should" is "I think, we should". Only sounds that are never words, and "you know" and "like" where commas set them apart.
    static func withoutFillers(_ words: [String]) -> [String] {
        var result: [String] = [], begins = false, isLast = false, index = 0
        while index < words.count {
            let word = words[index], (sound, mark) = parts(word), isOpen = endsSentence(result.last) || result.last?.hasSuffix(",") == true
            var count = 0
            if ["um", "umm", "uh", "uhh", "uhm", "erm", "er"].contains(sound.lowercased()), sound != "ER" { count = 1 }
            // "Ah, I see" is meant. "Ah, no, Tuesday" isn't.
            else if sound.lowercased() == "ah", mark == ",", index + 1 < words.count, ["no", "sorry", "wait"].contains(plain(parts(words[index + 1]).word)) { count = 1 }
            // "It was, like, huge" and "You know, it works". Not "I like it" or "you know what I mean".
            else if ["like", "ah"].contains(sound.lowercased()), mark == ",", result.last?.hasSuffix(",") == true { count = 1 }
            else if sound.lowercased() == "you", mark.isEmpty, isOpen, index + 1 < words.count, words[index + 1].lowercased() == "know," { count = 2 }
            guard count > 0 else {
                result.append(begins ? capitalized(word) : word)
                (begins, isLast, index) = (false, false, index + 1)
                continue
            }
            let end = parts(words[index + count - 1]).mark
            // "To the, uh, to the design team": what's said again after thinking was a start.
            let rest = words[(index + count)...]
            if count == 1, sound.lowercased() != "like", let length = (1...4).reversed().first(where: { length in
                result.count >= length && rest.count > length && zip(result.suffix(length), rest).allSatisfy { plain(parts($0).word) == plain(parts($1).word) && !parts($0).word.isEmpty }
                    && !result.suffix(length).contains { endsSentence($0) } && !rest.prefix(length).contains { endsSentence($0) }
            }) {
                if result.count == length || endsSentence(result[result.count - length - 1]) { begins = true }
                result.removeLast(length)
                (isLast, index) = (true, index + count)
                continue
            }
            if endsSentence(result.last) { begins = true }
            (isLast, index) = (true, index + count)
            guard let last = result.last, !endsSentence(last) else { continue }
            // The sentence still ends where it did, and a word that was only set apart by commas leaves none behind.
            if end.contains(where: ".?!".contains) { result[result.count - 1] = String(parts(last).word + end) }
            else if sound.lowercased() == "like" || count == 2 { result[result.count - 1] = String(parts(last).word) }
        }
        // No comma before nothing.
        if isLast, let last = result.last, last.hasSuffix(",") { result[result.count - 1] = String(last.dropLast()) }
        return result
    }

    /// What was taken back is left out: "at five, no, six" is "at six", "tell Rowan, I mean Ana" is "tell Ana", and "Scratch that." takes the sentence before it along.
    /// Only where it's plain what was replaced: a number, a day or a name by another, or a start that's made again ("to Rowan, no, to Ana").
    /// "No, I don't think so", "I mean it" and "actually it works" say what they say.
    static func corrected(_ words: [String]) -> [String] {
        // Each with whether what follows may also be a start made again, which an apology or a second thought needn't be.
        let turns: [([String], Bool)] = [(["no", "wait"], true), (["wait", "no"], true), (["actually", "make", "it"], false), (["i", "mean"], true), (["or", "rather"], true),
                                         (["no"], true), (["sorry"], false), (["wait"], false), (["actually"], false), (["rather"], false)]
        let starts: Set = ["to", "at", "on", "in", "for", "with", "from", "by", "the", "a", "an", "my", "his", "her", "our", "their", "this", "that", "next", "last"]
        var result: [String] = [], index = 0, begins = false
        // The longest that's said here, "no, wait," with or without the comma inside.
        func turn(_ said: [String], _ turns: [([String], Bool)]) -> ([String], Bool) {
            turns.first { turn in said.starts(with: turn.0) && (0..<turn.0.count - 1).allSatisfy { ["", ","].contains(parts(words[index + $0]).mark) } } ?? ([], false)
        }
        /// Or of the sentence that has just ended.
        func sentenceStart(at isStop: Bool = false) -> Int { (result.dropLast(isStop ? 1 : 0).lastIndex { endsSentence($0) }).map { $0 + 1 } ?? 0 }
        while index < words.count {
            let said = words[index...].prefix(3).map { plain(parts($0).word) }
            // "Scratch that." is about the sentence it's in, or the one before if it stands alone.
            if said.starts(with: ["scratch", "that"]), parts(words[index]).mark.isEmpty, index + 2 == words.count || !parts(words[index + 1]).mark.isEmpty {
                if endsSentence(result.last), !result.isEmpty { result.removeLast() }
                result.removeSubrange(sentenceStart()...)
                (index, begins) = (index + 2, true)
                continue
            }
            // The recognizer often hears the break as the end of a sentence: "at 5. No, 6."
            let isAsked = result.last?.hasSuffix("?") == true, isStop = isAsked || result.last.map { $0.hasSuffix(".") && !$0.hasSuffix("..") } ?? false
            if let last = result.last, last.hasSuffix(",") || isStop, index + turn(said, turns).0.count < words.count, case let turn = turn(said, turns), !turn.0.isEmpty {
                let mark = parts(words[index + turn.0.count - 1]).mark, next = words[index + turn.0.count], new = parts(next).word
                // "No" and its like are set apart by commas. After "I mean" there needn't be one.
                let old = parts(last).word, isEnd = !parts(next).mark.isEmpty || index + turn.0.count + 1 == words.count
                let isPlain = isNumber(old) && isNumber(new) || isDay(old) && isDay(new)
                if mark == "," || mark.isEmpty && (turn.0.count > 1 || isPlain && isEnd) {
                    let after = index + turn.0.count + 1
                    // "At 5 p.m., no, 6 p.m." and "five dollars, no, six dollars": with what's counted said again, both go. Said once, it stays.
                    if isNumber(new), parts(next).mark.isEmpty || isEnd, result.count - 2 >= sentenceStart(at: isStop), let number = result.dropLast().last, isNumber(number) {
                        let unit = after < words.count && parts(next).mark.isEmpty ? parts(words[after]).word : ""
                        let isAgain = !unit.isEmpty && (plain(unit) == plain(old) || isHalf(unit) && isHalf(old))
                        if isAgain, !isStop || after + 1 == words.count || !parts(words[after]).mark.isEmpty {
                            result.removeLast(2)
                            index += turn.0.count
                            continue
                        }
                        if isHalf(old), isEnd {
                            result[result.count - 2] = String(new)
                            let mark = parts(next).mark
                            result[result.count - 1] = String(old) + (isHalf(old) && old.contains(".") ? "." : "") + (mark == "." && old.contains(".") ? "" : mark)
                            index = after
                            continue
                        }
                    }
                    if !isStop, let again = result[sentenceStart()...].suffix(5).lastIndex(where: { plain($0) == plain(new) }), turn.1, starts.contains(plain(new)) {
                        result.removeSubrange(again...)
                        index += turn.0.count
                        continue
                    }
                    // "On the table. No, on the shelf." A few words that end the sentence, not "No, on second thought, leave it."
                    if isStop, !isAsked, turn.1, starts.contains(plain(new)), let end = words[(index + turn.0.count)...].prefix(4).firstIndex(where: { !parts($0).mark.isEmpty }),
                       parts(words[end]).mark == ".", let again = result[sentenceStart(at: true)...].suffix(5).lastIndex(where: { plain($0) == plain(new) }) {
                        result.removeSubrange(again...)
                        index += turn.0.count
                        continue
                    }
                    if isPlain && (!isStop || isEnd || isDay(new) && ["at", "in", "on", "for", "morning", "afternoon", "evening", "night"].contains(plain(parts(words[index + turn.0.count + 1]).word)))
                        || isEnd && !isAsked && isName(old) && isName(new) && result.count - 1 > sentenceStart(at: isStop) && (!isStop || turn.1) {
                        result.removeLast()
                        index += turn.0.count
                        // Still a question.
                        if isAsked, parts(next).mark == "." {
                            result.append(new + "?")
                            index += 1
                        }
                        continue
                    }
                }
            }
            result.append(begins ? capitalized(words[index]) : words[index])
            (index, begins) = (index + 1, false)
        }
        return result
    }

    /// Which half of the day.
    private static func isHalf(_ word: some StringProtocol) -> Bool { ["am", "pm"].contains(word.lowercased().filter { $0 != "." }) }

    private static func isNumber(_ word: some StringProtocol) -> Bool {
        let numbers: Set = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve", "thirteen", "fourteen", "fifteen", "sixteen",
                            "seventeen", "eighteen", "nineteen", "twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety", "hundred", "thousand", "noon", "midnight"]
        let digits = word.drop { "$€£₹".contains($0) }
        return numbers.contains(word.lowercased()) || digits.first?.isNumber == true && digits.allSatisfy { $0.isNumber || ":.,%".contains($0) }
    }

    private static func isDay(_ word: some StringProtocol) -> Bool {
        ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday", "today", "tomorrow", "january", "february", "march", "april", "may", "june", "july",
         "august", "september", "october", "november", "december"].contains(word.lowercased())
    }

    private static func isName(_ word: some StringProtocol) -> Bool { word.first?.isUppercase == true && word.count > 1 && word.dropFirst().contains(where: \.isLowercase) && !isDay(word) }

    /// "the the first" is "the first", "we should we should" is said once, and so is a start made twice: "send it to, send it to Ana".
    /// Only what nobody says twice on purpose: "had had", "that that", "no no", "he said he said", "very good, very good." and "again and again and again" stay.
    static func withoutRepeats(_ words: [String]) -> [String] {
        let articles: Set = ["the", "a", "an"], people: Set = ["i", "we", "you", "they", "he", "she", "it"]
        let helpers: Set = ["should", "would", "could", "can", "can't", "will", "won't", "am", "are", "is", "was", "were", "have", "has", "had", "do", "don't", "didn't"]
        let alone = articles.union(["and", "but", "or", "i", "we", "they", "she", "our", "your", "their", "if", "would", "could", "should", "i'm", "i'll", "we're", "it's"])
        var result: [String] = [], skip = 0
        for (index, word) in words.enumerated() {
            let mark = parts(word).mark, now = plain(parts(word).word), count = result.count
            guard skip == 0 else { skip -= 1; continue }
            // Two to four words, a comma, and the same words again with more to come. Three and more also without the comma, which not every recognizer hears.
            // Two only where they can't be someone's words reported: "he said, he said no" stays.
            if let length = (2...4).reversed().first(where: { length in
                count >= length && index + length < words.count && (result[count - 1].hasSuffix(",") || length > 2 && parts(result[count - 1]).mark.isEmpty)
                    && !result[count - 1].dropLast().contains(where: ".,!?;:".contains)
                    && (length > 2 || articles.union(["to", "at", "on", "in", "for", "with", "from", "by", "of"]).contains(now) || people.contains(now) && helpers.contains(plain(parts(words[index + 1]).word)))
                    && (0..<length).allSatisfy { plain(parts(result[count - length + $0]).word) == plain(parts(words[index + $0]).word) }
                    && (0..<length - 1).allSatisfy { parts(result[count - length + $0]).mark.isEmpty && parts(words[index + $0]).mark.isEmpty }
                    && !parts(words[index + length - 1]).mark.contains(where: ".?!".contains)
            }) {
                if result[count - 1].hasSuffix(",") { result[count - 1].removeLast() }
                skip = length - 1
            // Without a comma, punctuation in between means it was meant: the words before only match without any.
            } else if count >= 1, plain(result[count - 1]) == now, alone.contains(now) {
                result[count - 1] += mark
            } else if count >= 3, plain(result[count - 2]) == now, plain(result[count - 3]) == plain(result[count - 1]),
                      articles.contains(plain(result[count - 1])) || people.contains(plain(result[count - 1])) && helpers.contains(now) {
                result.removeLast()
                result[count - 2] += mark
            } else {
                result.append(word)
            }
        }
        return result
    }

    /// "Is it ready question mark" is "Is it ready?", and so with "exclamation mark" and "full stop", where a clause ends on them.
    /// "Put a question mark there" and "come to a full stop." are about the marks. "Period" and "comma" are always words.
    static func withMarks(_ words: [String]) -> [String] {
        var result: [String] = [], index = 0, begins = false
        while index < words.count {
            let pair = words[index...].prefix(2).map { plain(parts($0).word) }
            if let last = result.last, parts(last).mark.isEmpty, !["a", "an", "the", "this", "that", "one", "another", "no"].contains(plain(last)), parts(words[index]).mark.isEmpty,
               let mark = [["question", "mark"]: "?", ["exclamation", "mark"]: "!", ["exclamation", "point"]: "!", ["full", "stop"]: "."][pair],
               index + 2 == words.count || !parts(words[index + 1]).mark.isEmpty {
                result[result.count - 1] += mark
                (index, begins) = (index + 2, true)
                continue
            }
            result.append(begins ? capitalized(words[index]) : words[index])
            (index, begins) = (index + 1, false)
        }
        return result
    }

    /// "First, bread. Second, milk. Third, eggs." is a list of three lines, and so is what the recognizer already numbered. Only from three on, in order, each with something to it.
    /// "The first one was good, the second one bad" and "One, two, three, go!" are sentences.
    static func withList(_ words: [String]) -> [String] {
        let places = [["first", "firstly", "1st", "one"], ["second", "secondly", "2nd", "two"], ["third", "thirdly", "3rd", "three"], ["fourth", "fourthly", "4th", "four"], ["fifth", "5th", "five"],
                      ["sixth", "6th", "six"], ["seventh", "7th", "seven"], ["eighth", "8th", "eight"], ["ninth", "9th", "nine"], ["tenth", "10th", "ten"]]
        var found: [Int] = []
        for (index, word) in words.enumerated() where found.count < places.count && index + 1 < words.count && index > (found.last ?? -2) + 1 {
            let (said, mark) = parts(word), begins = endsSentence(index > 0 ? words[index - 1] : nil), follows = index > 0 && !parts(words[index - 1]).mark.isEmpty
            if word == "\(found.count + 1)." {
                if begins || follows { found.append(index) }
            } else if let which = places[found.count].firstIndex(of: plain(said)) {
                // With its own comma after a pause. At the start of a sentence "First we" will do, but "One day" won't.
                if (begins || follows) && (mark == "," || mark == ":") || begins && mark.isEmpty && which < places[found.count].count - 1 { found.append(index) }
            }
        }
        guard found.count >= 3 else { return words }
        var result = words
        for (number, index) in found.enumerated() {
            result[index] = (index == 0 ? "" : "\n") + "\(number + 1)."
            result[index + 1] = capitalized(result[index + 1])
            // What was heard as one long sentence ends before each item.
            if index > 0, !endsSentence(result[index - 1]) { result[index - 1] = parts(result[index - 1]).word + "." }
        }
        return result
    }

    /// "New line." and "New paragraph.", said as sentences of their own, are line breaks. In "add a new line" they're words.
    static func withLines(_ words: [String]) -> String {
        var text = "", index = 0
        while index < words.count {
            let word = words[index]
            if index + 1 < words.count, word.lowercased() == "new", endsSentence(index > 0 ? words[index - 1] : nil),
               let breaks = ["line": "\n", "paragraph": "\n\n"][parts(words[index + 1]).word.lowercased()],
               index + 2 == words.count || parts(words[index + 1]).mark.contains(where: ".?!".contains) {
                text += breaks
                index += 2
            } else {
                text += (text.isEmpty || text.hasSuffix("\n") || word.hasPrefix("\n") ? "" : " ") + word
                index += 1
            }
        }
        return text
    }

    /// Names with a spelling of their own, such as "GitHub", written that way. An ordinary word that's also a name is left alone.
    static func named(_ words: [String], _ names: [String]) -> [String] {
        let known = Dictionary(names.filter { $0.count > 2 && !$0.contains(" ") && $0.dropFirst().contains(where: \.isUppercase) }.map { ($0.lowercased(), $0) }) { first, _ in first }
        guard !known.isEmpty else { return words }
        return words.map { word in
            let (said, mark) = parts(word)
            return known[said.lowercased()].map { $0 + mark } ?? word
        }
    }

    /// Two recognizers heard the same thing. Where this one wrote something that isn't a word, and the other a word in the same place, the other's is taken.
    /// What may be a name stays: anything with a capital letter inside a sentence.
    public static func mended(_ text: String, with other: String, isWord: (String) -> Bool) -> String {
        var mine = text.split(whereSeparator: \.isWhitespace).map(String.init)
        let theirs = other.split(whereSeparator: \.isWhitespace).map(String.init), a = mine.map { plain(parts($0).word) }, b = theirs.map { plain(parts($0).word) }
        guard !a.isEmpty, !b.isEmpty, a.count * b.count < 500_000 else { return text }
        // How much the two have in common from each place on, to tell which words stand in the same place.
        var common = [[Int32]](repeating: [Int32](repeating: 0, count: b.count + 1), count: a.count + 1)
        for i in a.indices.reversed() {
            for j in b.indices.reversed() { common[i][j] = a[i] == b[j] ? common[i + 1][j + 1] + 1 : max(common[i + 1][j], common[i][j + 1]) }
        }
        var i = 0, j = 0, from = (0, 0)
        func mend(upTo end: (Int, Int)) {
            // Only a stretch of as many words on both sides says which word is which.
            guard end.0 - from.0 == end.1 - from.1 else { return }
            for (index, theirs) in zip(from.0..<end.0, theirs[from.1..<end.1]) {
                let (word, mark) = parts(mine[index]), new = parts(theirs).word, begins = endsSentence(index > 0 ? mine[index - 1] : nil)
                guard !word.isEmpty, !new.isEmpty, begins || word.first?.isUppercase != true, !isWord(String(word)), isWord(String(new)) else { continue }
                mine[index] = (begins ? capitalized(String(new)) : String(new)) + mark
            }
        }
        while i < a.count, j < b.count {
            if a[i] == b[j] {
                mend(upTo: (i, j))
                (i, j) = (i + 1, j + 1)
                from = (i, j)
            } else if common[i + 1][j] >= common[i][j + 1] { i += 1 } else { j += 1 }
        }
        mend(upTo: (a.count, b.count))
        return mine.joined(separator: " ")
    }

    /// A word or two aren't a sentence: "Sounds good", as it would be typed into a search field or a chat.
    static func withoutLoneStop(_ text: String) -> String {
        guard text.hasSuffix("."), text.split(whereSeparator: \.isWhitespace).count <= 2, !text.dropLast().contains(where: ".?!".contains) else { return text }
        return String(text.dropLast())
    }

    /// A message of a sentence or two is sent without its last full stop. A question mark stays, and so does everything in longer ones.
    public static func asMessage(_ text: String) -> String {
        guard text.hasSuffix("."), !text.hasSuffix(".."), !text.contains(where: \.isNewline),
              text.split(whereSeparator: \.isWhitespace).filter({ $0.last.map(".?!".contains) == true }).count <= 2 else { return text }
        return String(text.dropLast())
    }

    /// With a space when it goes on after a word or a sentence, and without a capital letter when it goes on in the middle of one.
    /// `before` is the text in front of the cursor, or the end of it.
    public static func joined(_ text: String, after before: String?, language: String = "en") -> String {
        guard let last = before?.last, text.first?.isNewline == false else { return text }
        var text = text
        let (word, _) = parts(String(text.prefix { !$0.isWhitespace }))
        if language == "en", let previous = before?.last(where: { !$0.isWhitespace }), previous.isLetter || previous.isNumber || ",;:".contains(previous),
           starts.contains(plain(word)), word == capitalized(word.lowercased()) {
            text = text.prefix(1).lowercased() + text.dropFirst()
        }
        guard !last.isWhitespace, !"([{“‘\"'/@#-".contains(last), text.first?.isPunctuation == false else { return text }
        return " " + text
    }

    /// Words a sentence often starts with, none of them a name.
    private static let starts: Set = ["the", "a", "an", "and", "but", "or", "so", "then", "it", "it's", "this", "that", "these", "those", "we", "you", "they", "he", "she",
                                      "if", "when", "while", "because", "to", "in", "on", "at", "for", "with", "from", "is", "are", "was", "were", "can", "could", "should", "would",
                                      "please", "let", "let's", "there", "here", "what", "which", "who", "how", "why", "where", "also", "just", "not", "my", "your", "our", "their",
                                      "as", "by", "of", "do", "does", "did", "have", "has", "had", "be", "yes", "no", "maybe", "about", "after", "before"]
}

/// Follows a dictation while it's spoken: when a pause makes it worth reading what there is so far, and which sentences are finished and needn't be read again.
public struct DictationPace: Sendable {
    private var loudness = SpeechLevel(), toneless = 1.0
    /// In seconds of sound: all of it, how much of it was speech, and when that was last.
    public private(set) var length = 0.0, spoken = 0.0, lastSpoken = 0.0
    /// How far the last reading goes.
    public private(set) var read = 0.0
    /// The sentences that are finished, and the second the rest begins at.
    public private(set) var settled = "", from = 0.0
    /// When nobody spoke for half a second or more, since then.
    private var breaths: [ClosedRange<Double>] = []

    public init() {}

    /// Something was said that no reading has in it.
    public var isBehind: Bool { read < lastSpoken }

    /// More sound, `power` being the root mean square of its samples. True at a pause that could be the end.
    public mutating func add(power: Float, seconds: Double, isVoiced: Bool = true) -> Bool {
        length += seconds
        toneless = isVoiced ? 0 : toneless + seconds
        // Noise alone isn't talking, however loud.
        guard loudness.add(power: power, seconds: seconds) == 0 || toneless > 0.35 else {
            if spoken > 0, length - seconds - lastSpoken >= 0.5 { breaths.append(lastSpoken...(length - seconds)) }
            spoken += seconds
            lastSpoken = length
            return false
        }
        return length - lastSpoken > 0.22 && spoken > 0.2 && isBehind
    }

    /// Everything so far is being read.
    public mutating func willRead() { read = length }

    /// The words of a reading that began at `start`. A long one is cut after its last finished sentence, and only what follows is read from now on.
    public mutating func settle(_ words: [CallHearing.Word], from start: Double) {
        guard start == from, let seam = Self.seam(in: words, from: start, breaths: breaths) else { return }
        settled += (settled.isEmpty ? "" : " ") + words[..<seam.count].map(\.text).joined(separator: " ")
        from = seam.at
        breaths.removeAll { $0.upperBound <= from }
    }

    /// Where a stretch of more than ten seconds can be cut without harm: in the middle of the breath after its last sentence that has one. The words before it won't change.
    /// The breaths are the ones that were heard. For the recognizer a word lasts until the next one, which it also hears begin a little early.
    static func seam(in words: [CallHearing.Word], from start: Double, breaths: [ClosedRange<Double>]) -> (count: Int, at: Double)? {
        guard let last = words.last, last.end - start > 10 else { return nil }
        // Not after the last word: what comes next may belong to it.
        for index in words.indices.dropLast().reversed() where words[index].text.last.map(".?!".contains) == true {
            let word = words[index], next = words[index + 1]
            guard let breath = breaths.last(where: { $0.lowerBound > word.start && $0.lowerBound < next.start + 0.25 }) else { continue }
            let middle = (breath.lowerBound + breath.upperBound) / 2
            // A word said too quietly to be heard as one stays with what follows. And a long stretch after the cut would all be read anew, when most of it needn't be.
            return next.start > middle - 0.3 && last.end - middle < 12 ? (index + 1, middle) : nil
        }
        return nil
    }
}
