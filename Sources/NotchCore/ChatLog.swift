import Foundation

/// Reads the end of the file Claude Code keeps for a chat.
public enum ChatLog {
    /// The last thing the agent said or asked. `end` is the end of the file, which may begin in the middle of a line.
    public static func lastMessage(in end: Data) -> String? {
        for line in end.split(separator: UInt8(ascii: "\n")).reversed() {
            guard let entry = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any], entry["type"] as? String == "assistant",
                  entry["isSidechain"] as? Bool != true, let message = entry["message"] as? [String: Any], let parts = message["content"] as? [[String: Any]] else { continue }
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
