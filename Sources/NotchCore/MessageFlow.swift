import Foundation

/// What sending a message needs from a chat app.
@MainActor
public protocol ChatApp {
    /// The window's title, which names the open conversation.
    func title() -> String
    /// The focused element: which one, whether it can be typed in, and what it holds.
    func focus() -> (id: Int, isField: Bool, value: String)
    /// All text on screen.
    func texts() async -> [String]
    func key(_ name: String, _ modifiers: Set<String>) throws
    func type(_ text: String) async
    /// Asks the user when the message is critical. Throws when they say no.
    func approve(_ text: String, to conversation: String) async throws
}

/// Sends one direct message in Slack or Discord in a single go. Each step waits for the app itself rather than a fixed time, and the
/// message is typed only once the right conversation is known to be open.
@MainActor
public enum MessageFlow {
    /// Nothing was sent, so it's safe to try another way.
    public struct NotSent: Error { public var reason: String }

    public static func send(_ text: String, to person: String, in app: ChatApp, patience: Double = 1) async throws -> String {
        let start = app.focus()
        try app.key("k", ["command"])
        guard await wait(1.5 * patience, { let now = app.focus(); return now.isField && now.id != start.id }) else {
            throw NotSent(reason: "The switcher didn't open.")
        }
        let switcher = app.focus().id
        await app.type(person)
        var people: Set<String> = []
        let end = Date().addingTimeInterval(1.2 * patience)
        repeat {
            try await Task.sleep(for: .seconds(0.06 * patience))
            people = names(matching: person, in: await app.texts())
        } while people.isEmpty && Date() < end
        // Two people with this name: whoever is listed first would be a guess.
        guard people.count == 1 else {
            try app.key("escape", [])
            throw NotSent(reason: people.isEmpty ? "Nobody called \(person) was listed." : "Several people match: \(people.sorted().joined(separator: ", ")).")
        }
        try app.key("return", [])

        guard await wait(2 * patience, { isConversation(app.title(), with: person) && app.focus().id != switcher && app.focus().isField }) else {
            throw NotSent(reason: "The conversation with \(person) didn't open. The window is “\(app.title())”.")
        }
        let conversation = app.title(), field = app.focus()
        guard squeeze(field.value).isEmpty || field.value.lowercased().hasPrefix("message ") else {
            throw NotSent(reason: "There's an unfinished message in \(conversation) that must not be sent or lost.")
        }
        await app.type(text)
        guard await wait(1 * patience, { holds(app.focus().value, text) }) else {
            throw NotSent(reason: "The text was typed in \(conversation) but couldn't be checked, so it wasn't sent. Look before typing again.")
        }
        try await app.approve(text, to: conversation)
        // The user may have moved on in the meantime.
        guard app.title() == conversation, holds(app.focus().value, text) else {
            throw NotSent(reason: "The window changed before sending. The text is typed but not sent.")
        }
        try app.key("return", [])
        let name = conversation.components(separatedBy: " - ")[0]
        guard await wait(1 * patience, { !holds(app.focus().value, text) }) else {
            return "I pressed Return, but the message still seems to be in the field for \(name). Please check it."
        }
        return "Sent to \(name)."
    }

    /// Full names that fit, such as “Rowan Rai” for “rowan”.
    static func names(matching person: String, in texts: [String]) -> Set<String> {
        let escaped = NSRegularExpression.escapedPattern(for: person)
        guard let expression = try? NSRegularExpression(pattern: "(?<![\\p{L}])(?i:\(escaped))(?![\\p{L}])(?: \\p{Lu}[\\p{L}'-]*)?") else { return [] }
        var found: Set<String> = []
        for text in texts {
            for match in expression.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                if let range = Range(match.range, in: text) { found.insert(text[range].lowercased()) }
            }
        }
        // The typed name itself shows up too, in the search field.
        let fuller = found.filter { $0 != person.lowercased() }
        return fuller.isEmpty ? found : fuller
    }

    /// One person's conversation, not a channel or a group that includes them.
    static func isConversation(_ title: String, with person: String) -> Bool {
        let name = title.components(separatedBy: " - ")[0]
        guard !name.contains(","), !name.contains("#"), !name.lowercased().contains("(channel)") else { return false }
        let words = Set(name.lowercased().split { !$0.isLetter && $0 != "'" }.map(String.init))
        return person.lowercased().split(separator: " ").allSatisfy { words.contains(String($0)) }
    }

    private nonisolated static func squeeze(_ text: String) -> String { String(text.lowercased().filter { $0.isLetter || $0.isNumber }) }

    /// Whether a field contains a text, however the app reformats it.
    public nonisolated static func holds(_ value: String, _ text: String) -> Bool {
        let wanted = squeeze(text)
        guard wanted.isEmpty else { return squeeze(value).contains(wanted) }
        // "?" or an emoji has no letters, and nothing is in every field.
        let signs = text.filter { !$0.isWhitespace }
        return !signs.isEmpty && value.filter { !$0.isWhitespace }.contains(signs)
    }

    public static func wait(_ seconds: Double, _ isReady: () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while !isReady() {
            guard Date() < end else { return false }
            try? await Task.sleep(for: .milliseconds(15))
        }
        return true
    }
}
