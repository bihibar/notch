import Foundation

/// Decisions for talking back and forth, kept apart from the audio so they can be tested.
public enum LiveTalk {
    /// How long without a new word means the user is done, even if it isn't quiet. Longer than any pause.
    public static let patience = 2.2

    /// How long a pause means the user is done. Short for something that's clearly complete, longer mid-thought.
    public static func pause(after text: String) -> Double {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if isStop(text) || isGoodbye(text) || answer(text) != nil { return 0.3 }
        let last = words(text).last ?? ""
        // More is coming after words like these, whatever the punctuation says.
        if ["and", "or", "but", "so", "to", "the", "a", "an", "in", "on", "with", "for", "saying", "that", "um", "uh", "like", "because", "of", "my"].contains(last) { return 1.5 }
        // A message's text could go on, so those get a little longer than "open Slack".
        if let command = QuickCommand.parse(text) { return command.tool == "app_message" ? 0.8 : 0.35 }
        return ".?!".contains(text.last ?? " ") ? 0.5 : 0.9
    }

    public static func words(_ text: String) -> [String] {
        text.lowercased().replacingOccurrences(of: "’", with: "'").split { !$0.isLetter && !$0.isNumber && $0 != "'" }.map(String.init)
    }

    /// Without headphones the microphone also hears the reply. Drops what matches it, and returns what the user said on top.
    public static func removingEcho(_ heard: String, of spoken: String) -> String {
        let said = words(spoken)
        guard !said.isEmpty else { return heard }
        let pairs = Set(zip(said, said.dropFirst()).map { "\($0) \($1)" }), known = Set(said)
        let parts = heard.split(whereSeparator: \.isWhitespace).map(String.init), plain = parts.map { words($0).joined(separator: " ") }
        let isEcho = plain.indices.map { i -> Bool in
            let next = i + 1 < plain.count && pairs.contains("\(plain[i]) \(plain[i + 1])")
            let previous = i > 0 && pairs.contains("\(plain[i - 1]) \(plain[i])")
            return plain[i].isEmpty || next || previous || (plain.count == 1 && known.contains(plain[i]))
        }
        let kept = zip(parts, isEcho).filter { !$1 }.map(\.0)
        // Misheard echo leaves a stray word or two.
        let share = Double(kept.count) / Double(max(1, parts.count))
        return share < 0.34 && !isStop(kept.joined(separator: " ")) ? "" : kept.joined(separator: " ")
    }

    private static func phrase(_ text: String) -> String { words(text).joined(separator: " ") }

    public static func isStop(_ text: String) -> Bool {
        ["stop", "stop it", "stop that", "cancel", "cancel that", "never mind", "nevermind", "wait stop", "no stop", "hold on", "shut up", "be quiet", "quiet"].contains(phrase(text))
    }

    /// The user is done talking to it. "Close" alone means this conversation; an app has to be named, or at least called one.
    public static func isGoodbye(_ text: String) -> Bool {
        var rest = words(text)
        let before: Set = ["okay", "ok", "alright", "now", "yeah", "yes", "so", "and", "please", "cool", "great", "perfect", "thanks", "you", "can", "could", "just", "ahead", "um", "uh", "notch"]
        let after: Set = ["now", "please", "thanks", "okay", "ok", "then"]
        while let first = rest.first, rest.count > 1, before.contains(first) { rest.removeFirst() }
        while let last = rest.last, rest.count > 1, after.contains(last) { rest.removeLast() }
        if ["close", "close it", "close this", "close that", "close notch", "close yourself", "close the voice", "close voice mode", "close the conversation", "close the chat",
            "close the dictation", "stop listening", "go back", "i'm done", "we're done", "that's it", "exit", "dismiss"].contains(rest.joined(separator: " ")) { return true }
        return ["bye", "goodbye", "bye bye", "okay bye", "ok bye", "thanks bye", "thank you bye", "that's all", "that's all thanks", "that's it thanks", "hang up", "end call", "end the call"].contains(phrase(text))
    }

    /// Whether these words are something for it. Until they are, what it said last stays where it is.
    /// `isOver`: the user has paused, so there won't be more.
    public static func isMeant(_ text: String, isOver: Bool, after reply: String) -> Bool {
        if isOver, isStop(text) || isGoodbye(text) { return true }
        let sounds: Set = ["um", "uh", "uhm", "hmm", "hm", "mm", "mhm", "mmm", "ah", "oh", "er", "eh", "huh"]
        let words = words(text).filter { !sounds.contains($0) }
        guard isOver else { return words.count >= (reply.isEmpty ? 1 : 3) }
        // "Okay" after an answer needs nothing. After a question it does.
        let nods: Set = ["okay", "ok", "yeah", "yep", "right", "cool", "nice", "great", "good", "thanks", "thank", "you", "alright", "perfect", "i", "see", "got", "it"]
        let isAsked = reply.contains("?") || reply.contains("pick:")
        return !words.isEmpty && (isAsked || reply.isEmpty || !words.allSatisfy(nods.contains))
    }

    /// A clear yes or no to a question, and only when that's all that was said.
    public static func answer(_ text: String) -> Bool? {
        switch phrase(text) {
        case "yes", "yeah", "yep", "yes please", "yes send it", "send it", "yes do it", "do it", "go ahead", "yes go ahead", "confirm": return true
        case "no", "nope", "no thanks", "no don't", "don't", "don't send it", "don't do it", "cancel", "stop", "never mind", "nevermind": return false
        default: return nil
        }
    }
}
