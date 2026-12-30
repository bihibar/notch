import Foundation

/// Requests plain enough to carry out at once, without Claude. Anything with a twist returns nil and goes to Claude,
/// so a wrong guess costs time, never a wrong action.
public struct QuickCommand: Equatable, Sendable {
    public var tool: String
    public var values: [String: String]

    public init(_ tool: String, _ values: [String: String] = [:]) {
        self.tool = tool
        self.values = values
    }

    public var input: ToolInput { ToolInput(values) }

    public static let messagingApps = ["slack", "discord"]

    public static func parse(_ request: String, isDictated: Bool = false) -> QuickCommand? {
        guard !request.contains("\n") else { return nil }
        var text = request.trimmingCharacters(in: .whitespaces)
        // Politeness only. Any other word in front, such as "don't", leaves the request unmatched.
        while let polite = text.range(of: #"^(okay|ok|hey|please|pls|can (yo)?u|could (yo)?u|now)[, ]+"#, options: [.regularExpression, .caseInsensitive]) {
            text.removeSubrange(polite)
        }
        if let message = message(text, isDictated: isDictated) { return message }
        text = text.replacingOccurrences(of: #"[.!?]+$|( for me)?( please| pls)?[.!?]*$"#, with: "", options: [.regularExpression, .caseInsensitive])

        if let found = match(#"^(?:open|launch)(?: up)? (?:the )?([\w.+-]+(?: [\w.+-]+){0,2}?)(?: app)?$"#, text) {
            let words = Set(found[0].lowercased().split(separator: " ").map(String.init))
            let vague: Set = ["it", "this", "that", "them", "a", "an", "my", "and", "file", "folder", "website", "page", "last", "latest", "in", "on", "new"]
            return words.isDisjoint(with: vague) && !found[0].contains(".") ? QuickCommand("open_app", ["name": found[0]]) : nil
        }
        if let found = match(#"^(?:set |start )?(?:a |an )?(?:timer for )?(\d{1,3})[ -]?(second|sec|minute|min|hour|hr)s?(?: timer)?$"#, text), text.lowercased().contains("timer"),
           let count = Int(found[0]), count > 0 {
            let unit = found[1].lowercased()
            return QuickCommand("set_timer", ["seconds": String(count * (unit.hasPrefix("s") ? 1 : unit.hasPrefix("m") ? 60 : 3600))])
        }
        if let found = match(#"^remember (?:that )?(.{4,200})$"#, text), !["this", "that", "it", "when", "what", "how"].contains(found[0].lowercased().split(separator: " ")[0]) {
            return QuickCommand("remember", ["fact": found[0]])
        }
        if let found = match(#"^(?:take a note|note down|make a note|write down|note)(?: that| saying)?:? (.{3,})$"#, text),
           found[0].range(of: #"^(this|that|it|what|the (above|following))\b|\b(and|then) (send|open|text|tell)\b"#, options: [.regularExpression, .caseInsensitive]) == nil {
            return QuickCommand("save_note", ["text": found[0]])
        }
        switch text.lowercased() {
        case "pause", "pause music", "pause the music", "stop the music": return QuickCommand("control_music", ["action": "pause"])
        case "next song", "next track", "skip", "skip this song": return QuickCommand("control_music", ["action": "next"])
        case "previous song", "previous track": return QuickCommand("control_music", ["action": "previous"])
        default: return nil
        }
    }

    private static func message(_ text: String, isDictated: Bool) -> QuickCommand? {
        let apps = (messagingApps + ["twitter", "x", "whatsapp", "instagram", "linkedin", "telegram", "messages", "imessage"]).joined(separator: "|"), name = #"([\p{L}'.-]+(?: [\p{L}'.-]+){0,2}?)"#
        let forms = [
            (#"^(?:open )?(APP) and (?:text|dm|message|tell) NAME (?:saying |that |saying that )?[“"]?(.+?)[”"]?$"#, [1, 0, 2]),
            (#"^(?:my )?(APP) is (?:already )?open(?: (?:in|on) (?:the|my) browser)?,? (?:and |so )?(?:can (?:yo)?u |could (?:yo)?u |please )?(?:text|dm|message|tell) NAME (?:saying |that |saying that )[“"]?(.+?)[”"]?$"#, [1, 0, 2]),
            (#"^(?:text|dm|message|tell) NAME (?:in|on) (APP) (?:saying |that |saying that )[“"]?(.+?)[”"]?$"#, [0, 1, 2]),
        ]
        for (form, order) in forms {
            guard let found = match(form.replacingOccurrences(of: "APP", with: apps).replacingOccurrences(of: "NAME", with: name), text) else { continue }
            let person = found[order[0]], message = found[order[2]]
            if order[0] == 1, text.range(of: #" (saying|that) "#, options: [.regularExpression, .caseInsensitive]) == nil { return nil }
            let personWords = Set(person.lowercased().split(separator: " ").map(String.init))
            guard personWords.isDisjoint(with: ["him", "her", "them", "it", "me", "us", "everyone", "all", "someone", "team", "the", "my", "and", "in", "on", "about", "saying", "that"])
            else { return nil }
            // Points at something else, or carries another request.
            let unclear = #"^(this|that|it|the same|so|hi to|about .*|regarding .*)$|\b(and|then|also)( then| also)? (open|text|dm|message|tell|remind|send|set|call|close|search|find|ask|play|switch)\b"#
                + #"|\b(the (above|following)|attached|screenshot|clipboard|translate|in (hindi|french|spanish|german|nepali))\b"#
            guard message.range(of: unclear, options: [.regularExpression, .caseInsensitive]) == nil else { return nil }
            guard personWords.allSatisfy({ $0 != "not" }) else { return nil }
            var values = ["app": found[order[1]].capitalized, "person": person, "text": message]
            // A misheard name is found out when nobody matches, and Claude then sorts it out.
            if isDictated { values["text"] = message.prefix(1).uppercased() + message.dropFirst() }
            return QuickCommand("app_message", values)
        }
        return nil
    }

    private static func match(_ pattern: String, _ text: String) -> [String]? {
        guard let expression = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
              let result = expression.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (1..<result.numberOfRanges).map { Range(result.range(at: $0), in: text).map { String(text[$0]) } ?? "" }
    }
}
