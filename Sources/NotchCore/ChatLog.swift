import Foundation

/// Reads the end of the file Claude Code keeps for a chat.
public enum ChatLog {
    /// The last thing the agent said or asked. `end` is the end of the file, which may begin in the middle of a line.
    public static func lastMessage(in end: Data) -> String? {
        for line in end.split(separator: UInt8(ascii: "\n")).reversed() {
            guard let entry = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any], entry["type"] as? String == "assistant",
                  entry["isSidechain"] as? Bool != true, !(entry["parent_tool_use_id"] is String), let message = entry["message"] as? [String: Any], let parts = message["content"] as? [[String: Any]] else { continue }
            let texts = parts.compactMap { part -> String? in
                switch part["type"] as? String {
                case "text": return part["text"] as? String
                case "tool_use" where part["name"] as? String == "AskUserQuestion":
                    let questions = (part["input"] as? [String: Any])?["questions"] as? [[String: Any]] ?? []
                    return questions.compactMap { question in
                        guard let text = question["question"] as? String else { return nil }
                        let options = (question["options"] as? [[String: Any]] ?? []).compactMap { $0["label"] as? String }
                        return ([text] + options.map { "• " + $0 }).joined(separator: "\n")
                    }.joined(separator: "\n\n")
                default: return nil
                }
            }
            let text = texts.joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { return text }
        }
        return nil
    }

    /// The same for Codex, from the end of its own log.
    public static func lastCodexMessage(in end: Data) -> String? {
        for line in end.split(separator: UInt8(ascii: "\n")).reversed() {
            guard line.range(of: Data("assistant".utf8)) != nil || line.range(of: Data("last_agent_message".utf8)) != nil,
                  let entry = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any], let payload = entry["payload"] as? [String: Any] else { continue }
            var text = payload["last_agent_message"] as? String ?? ""
            if payload["type"] as? String == "message", payload["role"] as? String == "assistant" {
                text = (payload["content"] as? [[String: Any]] ?? []).compactMap { $0["text"] as? String }.joined(separator: "\n\n")
            }
            text = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { return text }
        }
        return nil
    }

    /// An answer as it reads best in a small panel: marks for headings, lists and code become plain type, and a very long one is cut
    /// where a sentence or a line ends.
    public static func brief(_ text: String, limit: Int = 1800) -> (text: String, isCut: Bool) {
        var lines: [String] = [], isCode = false
        for line in text.components(separatedBy: "\n") {
            var line = line
            let start = line.drop { $0 == " " }, indent = String(line.prefix(line.count - start.count))
            if start.hasPrefix("```") { isCode.toggle(); continue }
            if !isCode {
                let marks = start.prefix { $0 == "#" }.count
                if (1...6).contains(marks), start.dropFirst(marks).first == " " {
                    let title = start.dropFirst(marks).trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "**", with: "")
                    line = "**\(title)**"
                } else if ["- ", "* ", "+ "].contains(where: start.hasPrefix) {
                    line = indent + "• " + start.dropFirst(2)
                } else if start.count >= 3, start.allSatisfy({ "-*_ ".contains($0) }) {
                    continue
                } else if start.hasPrefix("|") {
                    if start.allSatisfy({ "|-: ".contains($0) }) { continue }
                    line = start.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " · ")
                }
            }
            // No more than one empty line at a time.
            if line.allSatisfy({ $0 == " " }), lines.last?.isEmpty != false { continue }
            lines.append(line.allSatisfy { $0 == " " } ? "" : line)
        }
        let whole = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard whole.count > limit else { return (whole, false) }
        let part = whole.prefix(limit)
        var end = part.lastIndex { $0 == "\n" } ?? part.startIndex
        if let stop = part.range(of: ". ", options: .backwards), stop.lowerBound > end { end = part.index(after: stop.lowerBound) }
        // One endless line.
        if part.distance(from: part.startIndex, to: end) < limit / 2 { end = part.lastIndex(of: " ") ?? part.endIndex }
        return (part[..<end].trimmingCharacters(in: .whitespacesAndNewlines), true)
    }

    /// Of a session, from the last part of its file. Chats can be a hundred megabytes long.
    public static func lastMessage(session: String, projects: URL) -> String? {
        guard !session.contains("/"), let folders = try? FileManager.default.contentsOfDirectory(at: projects, includingPropertiesForKeys: nil) else { return nil }
        for folder in folders {
            guard let file = try? FileHandle(forReadingFrom: folder.appendingPathComponent(session + ".jsonl")) else { continue }
            defer { try? file.close() }
            guard let size = try? file.seekToEnd() else { return nil }
            for part in [UInt64(200_000), 2_000_000] {
                try? file.seek(toOffset: size > part ? size - part : 0)
                if let data = try? file.readToEnd(), let text = lastMessage(in: data) { return text }
                if size <= part { break }
            }
            return nil
        }
        return nil
    }
}
