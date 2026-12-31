import Foundation

/// What dictation has learned from the user: words they corrected after it typed them, and short forms they wrote down themselves.
/// One "heard → written" a line, in a file they can read and edit.
public struct LearnedWords: Equatable, Sendable {
    public enum Change: Equatable, Sendable { case learned(String), forgot(String) }

    /// In the order they were learned. `heard` is in small letters.
    public private(set) var pairs: [(heard: String, written: String)] = []

    public static func == (one: LearnedWords, other: LearnedWords) -> Bool { one.text == other.text }

    public init(_ text: String = "") {
        for line in text.split(whereSeparator: \.isNewline) where !line.hasPrefix("#") {
            let sides = line.replacingOccurrences(of: "->", with: "→").split(separator: "→", maxSplits: 1).map { DictatedText.clean(String($0)) }
            if sides.count == 2, !sides[0].isEmpty, !sides[1].isEmpty { set(sides[0], sides[1]) }
        }
    }

    public var text: String {
        "# What dictation heard → what to write. One or two words are replaced wherever they're said; anything longer only when it's all that was said.\n"
            + pairs.map { "\($0.heard) → \($0.written)\n" }.joined()
    }

    /// Words for the recognizer to expect.
    public var names: [String] { pairs.filter { Self.isShort($0.heard) && Self.isShort($0.written) }.map(\.written) }

    private static func isShort(_ words: String) -> Bool { words.split(separator: " ").count <= 2 }

    private static func plain(_ word: some StringProtocol) -> String { DictatedText.parts(String(word)).word.lowercased().replacingOccurrences(of: "’", with: "'") }

    private mutating func set(_ heard: String, _ written: String) {
        let heard = heard.split(separator: " ").map(Self.plain).joined(separator: " ")
        pairs.removeAll { $0.heard == heard }
        pairs.append((heard, written))
    }

    /// What was said, with what's been learned written the way the user writes it. The punctuation after it stays.
    public func applied(to text: String) -> String {
        var words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        let said = words.map(Self.plain).joined(separator: " ")
        // A short form stands for something only when nothing else was said.
        if let whole = pairs.first(where: { $0.heard == said && !(Self.isShort($0.heard) && Self.isShort($0.written)) }) { return whole.written }
        for pair in pairs where Self.isShort(pair.heard) && Self.isShort(pair.written) {
            let heard = pair.heard.split(separator: " ").map(String.init)
            var index = 0
            while index + heard.count <= words.count {
                let last = words[index + heard.count - 1]
                // Not across a comma or a full stop.
                guard zip(words[index...], heard).allSatisfy({ Self.plain($0) == $1 }), words[index..<index + heard.count - 1].allSatisfy({ DictatedText.parts($0).mark.isEmpty }) else { index += 1; continue }
                words.replaceSubrange(index..<index + heard.count, with: [pair.written + DictatedText.parts(last).mark])
                index += 1
            }
        }
        return words.joined(separator: " ")
    }

    /// The user may have corrected what was typed. `field` is what's in the same field now.
    /// Learned only if one or two neighbouring words were changed into something with a spelling of its own and every other word is still there, in order.
    /// Never numbers or codes, and never one ordinary word for another, such as "their" for "there". Changing it back takes it out again.
    public mutating func learn(typed: String, field: String, isWord: (String) -> Bool) -> Change? {
        let old = typed.split(whereSeparator: \.isWhitespace).map(Self.plain)
        let new = Array(field.split(whereSeparator: \.isWhitespace).suffix(3000).map { DictatedText.parts(String($0)).word }), now = new.map(Self.plain)
        guard old.count >= 3, old.count <= 400 else { return nil }
        /// How many words from the start of what was typed are in the field from there on.
        func same(from first: Int) -> Int { zip(old, now[first...]).prefix { $0 == $1 }.count }
        // Still there as it was typed.
        if now.indices.contains(where: { same(from: $0) == old.count }) { return nil }
        for first in now.indices {
            let at = same(from: first)
            for (before, after) in [(1, 1), (1, 2), (2, 1), (2, 2)] where at + before <= old.count && first + at + after <= now.count {
                let rest = old[(at + before)...]
                // Every other word, in order, and at least two of them.
                guard at + rest.count >= 2, Array(now[(first + at + after)...].prefix(rest.count)) == Array(rest) else { continue }
                let heard = old[at..<at + before].joined(separator: " "), written = new[(first + at)..<(first + at + after)].joined(separator: " ")
                return change(heard, written, isWord: isWord)
            }
        }
        return nil
    }

    private mutating func change(_ heard: String, _ written: String, isWord: (String) -> Bool) -> Change? {
        // It was learned, typed that way, and the user put back what was heard.
        if let wrong = pairs.firstIndex(where: { $0.written.lowercased() == heard && $0.heard == written.lowercased() }) {
            return .forgot(pairs.remove(at: wrong).written)
        }
        let all = heard + " " + written
        guard all.allSatisfy({ $0.isLetter || " '’.-_".contains($0) }), written.count >= 3, heard.count >= 2 else { return nil }
        // A spelling of its own: not in the dictionary, or with a capital inside.
        let isOwn = written.split(separator: " ").contains { !isWord(String($0)) || $0.dropFirst().contains(where: \.isUppercase) }
        guard isOwn else { return nil }
        set(heard, written)
        return .learned(written)
    }
}
