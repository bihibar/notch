import Foundation

/// A call's notes file, in pieces to show.
public struct CallDocument: Equatable, Sendable {
    public enum Block: Equatable, Sendable {
        case heading(String)
        case bullet(String)
        case text(String)
        /// Speaker is nil for the user.
        case line(time: String, speaker: String?, text: String)
    }

    public var title = ""
    public var blocks: [Block] = []

    public init(_ document: String) {
        for paragraph in document.split(separator: "\n") {
            let line = paragraph.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if line.hasPrefix("# "), title.isEmpty { title = String(line.dropFirst(2)) }
            else if line.hasPrefix("#") { blocks.append(.heading(line.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces))) }
            else if line.hasPrefix("- ") || line.hasPrefix("* ") { blocks.append(.bullet(String(line.dropFirst(2)))) }
            else if let match = line.wholeMatch(of: #/\[(\d+:[\d:]+)\] ([^:]{1,60}): (.+)/#) {
                blocks.append(.line(time: String(match.1), speaker: match.2 == "You" ? nil : String(match.2), text: String(match.3)))
            } else { blocks.append(.text(line)) }
        }
    }
}
