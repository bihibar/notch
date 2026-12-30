#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

/// Finds a person's chat in whatever window is open, from what's on screen and where. Works for web pages and apps alike.
public enum ChatFinder {
    public struct Spot: Sendable {
        public var text: String
        public var frame: CGRect
        public var isField: Bool
        /// Its number, when it can be pressed.
        public var number: Int?
        public init(_ text: String, _ frame: CGRect, isField: Bool = false, number: Int? = nil) {
            self.text = text
            self.frame = frame
            self.isField = isField
            self.number = number
        }
    }

    public enum Result: Equatable, Sendable {
        /// Their chat is open: this is its field, and the name as shown.
        case open(field: Int, name: String)
        /// It's in the list and can be pressed.
        case listed(number: Int, name: String)
        case several([String])
        case none
    }

    public static func find(_ person: String, in spots: [Spot]) -> Result {
        // The lowest one: a page may have other fields above, and a chat's is at the bottom.
        let fields = spots.filter { $0.isField && $0.number != nil }, bottom = spots.map(\.frame.maxY).max() ?? 0
        let field = fields.filter { isMessageField($0.text) }.max { $0.frame.midY < $1.frame.midY }
            // Some have no name. Then only one right at the bottom will do.
            ?? fields.filter { $0.text.allSatisfy(\.isWhitespace) && $0.frame.maxY > bottom - 90 }.max { $0.frame.midY < $1.frame.midY }
        if let field, let number = field.number {
            // The name at the top of the column the field is in, not in the list beside it, and not in the messages.
            let column = spots.filter { !$0.isField && $0.frame.height > 8 && $0.frame.maxY < field.frame.minY && $0.frame.midX > field.frame.minX - 90 && $0.frame.midX < field.frame.maxX + 90 }
            let top = column.map(\.frame.minY).min() ?? 0
            let header = column.filter { $0.frame.minY < top + 90 && $0.text.count <= 60 }
            if let match = header.first(where: { fits(person, $0.text) }) {
                return match.text.contains(",") ? .several([match.text]) : .open(field: number, name: match.text)
            }
        }
        let left = field?.frame.minX ?? .infinity
        let rows = spots.filter { !$0.isField && $0.number != nil && $0.frame.midX < left && fits(person, String($0.text.prefix(40))) }
        // One chat can be several nested things to press: its row, its link, its name.
        var chats: [Spot] = []
        for row in rows.sorted(by: { $0.frame.height > $1.frame.height }) where !chats.contains(where: { abs($0.frame.midY - row.frame.midY) < max($0.frame.height, row.frame.height) / 2 + 2 }) {
            chats.append(row)
        }
        if chats.count > 1 { return .several(chats.map { String($0.text.prefix(40)) }) }
        return chats.first.map { .listed(number: $0.number!, name: String($0.text.prefix(40))) } ?? .none
    }

    /// The button that sends what's in a field: one that says so, or else the last one in its row, which is often just an arrow.
    public static func sendButton(in buttons: [(label: String, frame: CGRect)], beside field: CGRect) -> Int? {
        let near = buttons.indices.filter {
            let frame = buttons[$0].frame
            return frame.midX > field.midX && frame.minX < field.maxX + 120 && frame.midY > field.minY - 12 && frame.midY < field.maxY + 44
        }
        func says(_ index: Int, _ words: String) -> Bool { buttons[index].label.range(of: "\\b(\(words))\\b", options: [.regularExpression, .caseInsensitive]) != nil }
        if let named = near.first(where: { says($0, "send") && !says($0, "gift|money|payment|later|schedule") }) { return named }
        return near.filter { buttons[$0].label.isEmpty && buttons[$0].frame.width < 80 && buttons[$0].frame.width > 14 }.max { buttons[$0].frame.midX < buttons[$1].frame.midX }
    }

    /// A chat's field, and never one that posts, comments or searches.
    public static func isMessageField(_ label: String) -> Bool {
        let label = label.lowercased()
        guard label.range(of: #"\b(post|comment|search|address|url|happening|tweet|caption|title|subject|email|filter|find)\b"#, options: .regularExpression) == nil else { return false }
        return label.range(of: #"\b(message|imessage|chat|aa)\b"#, options: .regularExpression) != nil
    }

    /// Some apps give the grey hint as the field's value.
    public static func isPlaceholder(_ value: String) -> Bool { value.count < 40 && isMessageField(value) && words(value).count <= 4 }

    /// Whether a text starts with this person's name, allowing for a typo in longer names.
    static func fits(_ person: String, _ text: String) -> Bool {
        let wanted = words(person), shown = words(text)
        guard !wanted.isEmpty, shown.count >= wanted.count else { return false }
        // The name leads, though a badge or status may come first.
        return (0...min(2, shown.count - wanted.count)).contains { start in
            zip(wanted, shown[start...]).allSatisfy { isClose($0, $1) }
        }
    }

    private static func words(_ text: String) -> [String] {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).split { !$0.isLetter && !$0.isNumber && $0 != "_" }.map(String.init)
    }

    static func isClose(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        let allowed = min(a.count, b.count) >= 8 ? 2 : min(a.count, b.count) >= 5 ? 1 : 0
        guard allowed > 0, a.first == b.first, abs(a.count - b.count) <= allowed else { return false }
        let a = Array(a), b = Array(b)
        var row = Array(0...b.count)
        for i in 1...a.count {
            var diagonal = row[0]
            row[0] = i
            for j in 1...b.count {
                let cost = min(row[j] + 1, row[j - 1] + 1, diagonal + (a[i - 1] == b[j - 1] ? 0 : 1))
                diagonal = row[j]
                row[j] = cost
            }
        }
        return row[b.count] <= allowed
    }
}
