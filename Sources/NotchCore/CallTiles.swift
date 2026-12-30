#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

/// A piece of a call app's window, as it's described to screen readers.
public struct WindowPiece: Equatable, Sendable {
    /// Where in the list the piece around this one is. Nil for a window.
    public var parent: Int?
    public var texts: [String]
    /// Only plain text on the page, not a button's or picture's description.
    public var isText: Bool
    /// The page's own names for how it looks. They tell pieces of the same kind.
    public var classes: [String]
    public var size: CGSize

    public init(parent: Int?, texts: [String] = [], isText: Bool = false, classes: [String] = [], size: CGSize = .zero) {
        (self.parent, self.texts, self.isText, self.classes, self.size) = (parent, texts, isText, classes, size)
    }
}

/// Finds everyone's picture on a call page. Such pages change their inner names all the time, so nothing here depends on them: the
/// pictures are what's there several times, in the same form, each with a different person's name.
public enum CallTiles {
    public struct Tile: Equatable, Sendable {
        /// In the list that was searched.
        public var piece: Int
        public var name: String
        public var isUser: Bool
        public init(piece: Int, name: String, isUser: Bool) { (self.piece, self.name, self.isUser) = (piece, name, isUser) }
    }

    /// `known` are names the page gives elsewhere, such as on its buttons.
    public static func find(in pieces: [WindowPiece], user: String, known: [String] = []) -> [Tile] {
        struct Kind: Hashable { var tile: String; var name: String }
        var found: [Kind: [Int: [String]]] = [:]
        for (index, piece) in pieces.enumerated() where piece.isText {
            guard let text = piece.texts.first, isPlausible(text) else { continue }
            var above = piece.parent, style: String?, steps = 0
            // An icon's name is written as text too.
            if let around = piece.parent, pieces[around].classes.contains(where: { $0.contains("icon") || $0.contains("symbol") }) { continue }
            while let at = above, at < pieces.count, at != index, steps < 16 {
                let place = pieces[at]
                if style == nil, !place.classes.isEmpty { style = place.classes.joined(separator: " ") }
                if let kind = place.classes.first, place.size.width >= 90, place.size.height >= 60, let style {
                    found[Kind(tile: kind, name: style), default: [:]][at, default: []].append(text)
                }
                above = place.parent
                steps += 1
            }
        }
        var best: (score: Double, tiles: [Tile])?
        for (_, places) in found {
            guard places.count <= 60, places.allSatisfy({ Set($0.value).count == 1 }) else { continue }
            let names = places.mapValues { $0[0] }
            // Something that's the same on two of them is a label.
            guard Set(names.values).count == names.count else { continue }
            let confirmed = names.values.filter { name in known.contains { $0.caseInsensitiveCompare(clean(name)) == .orderedSame } }.count
            guard names.count >= 2 || confirmed == 1 else { continue }
            let area = places.keys.reduce(0.0) { $0 + pieces[$1].size.width * pieces[$1].size.height }
            let score = Double(confirmed) * 1e9 + area
            if score > best?.score ?? 0 {
                best = (score, names.sorted { $0.key < $1.key }.map { Tile(piece: $0.key, name: clean($0.value), isUser: isUser($0.value, user)) })
            }
        }
        return best?.tiles ?? []
    }

    static func clean(_ text: String) -> String {
        text.replacingOccurrences(of: #"\s*\([^)]*\)"#, with: "", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func isUser(_ text: String, _ user: String) -> Bool {
        let name = clean(text).lowercased(), own = user.lowercased()
        if text.range(of: #"\((?:you|me)\b"#, options: [.regularExpression, .caseInsensitive]) != nil || ["you", "me"].contains(name) || name == own { return true }
        // Signed in with a shorter or longer name.
        let a = name.split(separator: " "), b = own.split(separator: " ")
        guard let first = a.first, first == b.first else { return false }
        return a.count == 1 || b.count == 1 || a.last == b.last
    }

    /// Could be a person's name, going by its form alone.
    static func isPlausible(_ text: String) -> Bool {
        let name = clean(text)
        guard (2...50).contains(name.count), name.split(separator: " ").count <= 5, name.contains(where: \.isLetter),
              !name.contains(where: { "_:/@|•·?!=<>{}".contains($0) || $0.isNewline }) else { return false }
        // Meet's codes
        return name.range(of: #"^[a-z]{3}-[a-z]{4}-[a-z]{3}$"#, options: .regularExpression) == nil
    }
}

/// How everyone's picture looked over time. Whoever talks is marked somehow, and which mark that is shows from when there's talking.
public struct TileMarks: Equatable, Sendable {
    /// For the user's own picture.
    public static let user = ""

    private struct Look: Equatable, Sendable { var time: Double; var marks: [String: Set<Int>] }
    private var looks: [Look] = []
    private var ids: [String: Int] = [:]

    public init() {}
    public var isEmpty: Bool { looks.isEmpty }
    public var count: Int { looks.count }

    public mutating func add(time: Double, marks: [String: Set<String>]) {
        guard marks.count >= 2 || marks.keys.contains(where: { $0 != Self.user }) else { return }
        looks.append(Look(time: time, marks: marks.mapValues { Set($0.map { mark in
            if let id = ids[mark] { return id }
            ids[mark] = ids.count
            return ids.count - 1
        }) }))
    }

    /// When each of the others was marked as talking. Empty until one mark clearly goes with the talking. `theirs` and `mine` are
    /// words, or anything else that says when there was sound on each side.
    public func sightings(theirs: [CallHearing.Word], mine: [CallHearing.Word]) -> [SpeakerNames.Sighting] {
        let theirTalk = Self.spans(theirs), myTalk = Self.spans(mine)
        let looks = fresh
        // The page is a little behind, and so is looking at it.
        let sound = looks.map { look in (theirs: Self.contains(theirTalk, look.time - 0.4), mine: Self.contains(myTalk, look.time - 0.4)) }
        var best: (score: Double, mark: Int, isPresent: Bool)?
        for mark in ids.values {
            for isPresent in [true, false] {
                var right = 0, wrong = 0, missed = 0, quiet = 0, turns = 0, last: [String]?
                for (index, look) in looks.enumerated() {
                    let on = Self.marked(look, mark, isPresent), others = on.filter { $0 != Self.user }
                    if last != nil, last != on { turns += 1 }
                    last = on
                    switch sound[index] {
                    case (true, false): if others.count == 1 && on.count == 1 { right += 1 } else if on.isEmpty { missed += 1 } else { wrong += 1 }
                    case (false, true): if others.isEmpty { right += on.isEmpty ? 0 : 1 } else { wrong += 1 }
                    case (false, false): if !on.isEmpty { wrong += 1 } else { quiet += 1 }
                    case (true, true): break
                    }
                }
                guard right >= 4, turns >= 2, right >= 3 * wrong, Double(right) >= 0.35 * Double(right + missed) else { continue }
                let score = Double(right) - 2 * Double(wrong) + 0.2 * Double(quiet)
                if score > best?.score ?? 0 { best = (score, mark, isPresent) }
            }
        }
        guard let best else { return [] }
        return looks.compactMap { look in
            let on = Self.marked(look, best.mark, best.isPresent).filter { $0 != Self.user }
            return on.isEmpty ? nil : .init(look.time, on)
        }
    }

    /// A browser can stop drawing a page that's covered, which then looks as if the same person talked on and on. Only the start of a
    /// long stretch without any change is sure.
    private var fresh: [Look] {
        var result: [Look] = [], index = 0
        while index < looks.count {
            var end = index
            while end + 1 < looks.count, looks[end + 1].marks == looks[index].marks { end += 1 }
            let first = looks[index].time, isLong = looks[end].time - first > 12
            result += looks[index...end].filter { !isLong || $0.time - first < 3 }
            index = end + 1
        }
        return result
    }

    private static func marked(_ look: Look, _ mark: Int, _ isPresent: Bool) -> [String] {
        look.marks.filter { $0.value.contains(mark) == isPresent }.keys.sorted()
    }

    private static func spans(_ words: [CallHearing.Word]) -> [(start: Double, end: Double)] {
        words.sorted { $0.start < $1.start }.reduce(into: []) { spans, word in
            let end = min(word.end, word.start + 1.5)
            if let last = spans.last, word.start - last.end < 0.7 { spans[spans.count - 1].end = max(last.end, end) } else { spans.append((word.start, end)) }
        }
    }

    private static func contains(_ spans: [(start: Double, end: Double)], _ time: Double) -> Bool {
        var low = 0, high = spans.count
        while low < high { let middle = (low + high) / 2; if spans[middle].end < time { low = middle + 1 } else { high = middle } }
        return low < spans.count && spans[low].start <= time
    }
}
