import Foundation

/// What the assistant may do inside another app, written one step per line to keep requests short.
public enum AppStep: Equatable, Sendable {
    case press(Int)
    case type(String)
    case key(String, modifiers: Set<String>)
    case wait(Double)

    public static let keys: [String: UInt16] = [
        "return": 36, "enter": 76, "tab": 48, "space": 49, "delete": 51, "escape": 53, "left": 123, "right": 124, "down": 125, "up": 126,
        "home": 115, "end": 119, "pageup": 116, "pagedown": 121, "[": 33, "]": 30, ",": 43, ".": 47, "/": 44, "-": 27, "=": 24,
        "a": 0, "b": 11, "c": 8, "d": 2, "e": 14, "f": 3, "g": 5, "h": 4, "i": 34, "j": 38, "k": 40, "l": 37, "m": 46, "n": 45, "o": 31,
        "p": 35, "q": 12, "r": 15, "s": 1, "t": 17, "u": 32, "v": 9, "w": 13, "x": 7, "y": 16, "z": 6,
        "0": 29, "1": 18, "2": 19, "3": 20, "4": 21, "5": 23, "6": 22, "7": 26, "8": 28, "9": 25,
    ]

    public static func parse(_ text: String) throws -> [AppStep] {
        let steps = try text.split(whereSeparator: \.isNewline).map { line -> AppStep in
            let parts = line.trimmingCharacters(in: .whitespaces).split(separator: " ", maxSplits: 1).map(String.init)
            let rest = parts.count > 1 ? parts[1] : ""
            switch parts.first?.lowercased() {
            case "press": if let number = Int(rest.trimmingCharacters(in: .whitespaces)) { return .press(number) }
            case "type": if !rest.isEmpty { return .type(String(rest.filter { !$0.isNewline })) }
            case "wait": if let seconds = Double(rest) { return .wait(min(5, max(0, seconds))) }
            case "key":
                var names = rest.lowercased().split(separator: "+").map { $0.trimmingCharacters(in: .whitespaces) }
                let aliases = ["esc": "escape", "backspace": "delete", "cmd": "command", "opt": "option", "alt": "option", "ctrl": "control"]
                names = names.map { aliases[$0] ?? $0 }
                if let key = names.popLast(), keys[key] != nil,
                   names.allSatisfy({ ["command", "option", "control", "shift"].contains($0) }) { return .key(key, modifiers: Set(names)) }
            default: break
            }
            throw ToolError("Can't read the step “\(line)”. Use press N, type TEXT, key cmd+k or wait SECONDS.")
        }
        guard !steps.isEmpty, steps.count <= 12 else { throw ToolError("Give between 1 and 12 steps.") }
        return steps
    }
}

/// Rules for using other apps. What the user asks for is simply done, unless it's critical: hard to undo, costly, or life-changing.
public enum AppRules {
    /// Places where a few keystrokes could run anything, reveal secrets or approve things in the user's name.
    public static func isOffLimits(_ bundle: String) -> Bool {
        isTerminal(bundle) || ["com.apple.keychainaccess", "com.apple.Passwords", "com.1password.",
         "com.agilebits.", "com.bitwarden.", "com.lastpass.", "com.dashlane.", "com.apple.systempreferences", "com.apple.ScriptEditor2",
         "com.apple.Automator", "com.apple.shortcuts", "com.anthropic.claude", "com.bihibar.notch", "com.apple.SecurityAgent"]
            .contains { bundle.lowercased().hasPrefix($0.lowercased()) }
    }

    /// Where what's typed is a message to someone.
    public static func isChat(_ bundle: String) -> Bool {
        ["com.tinyspeck.slackmacgap", "com.hnc.Discord", "com.apple.MobileSMS", "net.whatsapp.WhatsApp", "ru.keepcoder.Telegram", "org.telegram.desktop",
         "org.whispersystems.signal-desktop", "com.microsoft.teams"].contains { bundle.lowercased().hasPrefix($0.lowercased()) }
    }

    /// Where a line break runs what's before it.
    public static func isTerminal(_ bundle: String) -> Bool {
        ["com.apple.Terminal", "com.googlecode.iterm2", "dev.warp.", "com.mitchellh.ghostty", "net.kovidgoyal.kitty", "org.alacritty",
         "io.alacritty", "com.github.wez", "co.zeit.hyper"].contains { bundle.lowercased().hasPrefix($0.lowercased()) }
    }

    private static func words(_ text: String) -> Set<String> { Set(text.lowercased().split { !$0.isLetter }.map(String.init)) }

    /// Pressing something with this label could lose, spend or commit to something.
    public static func isCritical(label: String) -> Bool {
        !words(label).isDisjoint(with: [
            "delete", "remove", "trash", "erase", "discard", "clear", "wipe", "reset", "uninstall", "deactivate", "revoke", "leave", "resign",
            "buy", "pay", "purchase", "order", "checkout", "subscribe", "transfer", "donate", "book", "sign", "agree", "accept",
            "allow", "approve", "authorize", "grant", "install", "merge", "deploy", "publish", "confirm",
        ])
    }

    /// A message with consequences well beyond the conversation, such as resigning, or one that gives away a secret.
    public static func isCritical(text: String) -> Bool {
        let text = text.lowercased().replacingOccurrences(of: "’", with: "'")
        return text.range(of: #"\b(resign(ing|ed|ation)?|i quit|i'?m quitting|quit(ting)? (my|the|this) (job|company|team)|(two|2)[ -]weeks?'? notice|"#
            + #"notice period|step(ping)? down|my last day|you'?re fired|let(ting)? you go|break(ing)? up with|divorce|"#
            + #"password|passcode|pin code|cvv|card number|account number|social security|ssn|api key|secret key)\b"#, options: .regularExpression) != nil
    }

    public static func isSecret(_ text: String) -> Bool {
        text.lowercased().range(of: #"\b(password|passcode|pin code|cvv|card number|social security|ssn|api key|secret key)\b|\b(\d[ -]?){13,19}\b"#, options: .regularExpression) != nil
    }

    /// A web address carrying something along, which could be private text on its way to whoever runs the site.
    public static func carriesData(_ address: String) -> Bool { address.contains("?") && address.contains("=") }

    /// Whether pressing this sends or submits what was written.
    static func commits(label: String) -> Bool {
        !words(label).isDisjoint(with: ["send", "post", "submit", "share", "reply", "tweet", "comment", "invite", "yes", "ok", "continue", "done", "save", "create", "apply"])
    }

    /// `draft` is what's been written so far. `isFlagged` is the assistant's own judgment that this is critical.
    public static func needsApproval(pressing label: String, draft: String = "", isFlagged: Bool = false) -> Bool {
        isCritical(label: label) || commits(label: label) && (isFlagged || isCritical(text: draft))
    }

    /// Return in a search box only looks something up. Anywhere else it may send. An address bar doesn't count: a web address can
    /// carry private text to whoever runs the site.
    public static func isSearch(role: String, subrole: String, label: String) -> Bool {
        if subrole == "AXSearchField" { return true }
        let words = words(label)
        return fields.contains(role)
            && !words.isDisjoint(with: ["search", "find", "filter", "jump", "switcher"]) && words.isDisjoint(with: ["message", "reply", "address", "url", "location"])
    }

    private static let fields = ["AXTextField", "AXComboBox", "AXTextArea"]

    /// Buttons in focus are pressed by Space and Return. For Return outside a field, `label` is the window's default button.
    public static func needsApproval(key: String, modifiers: Set<String>, role: String, subrole: String, label: String,
                                     draft: String = "", isFlagged: Bool = false) -> Bool {
        let isField = fields.contains(role)
        switch key {
        case "return", "enter":
            if isSearch(role: role, subrole: subrole, label: label) { return false }
            let isAddress = !words(label).isDisjoint(with: ["address", "url", "location"])
            return isFlagged || isCritical(text: draft) || !isField && isCritical(label: label) || isAddress && carriesData(draft)
        case "space": return !isField && needsApproval(pressing: label, draft: draft, isFlagged: isFlagged)
        // Outside a field, this deletes the selected thing itself.
        case "delete": return modifiers.contains("command") || !isField
        default: return false
        }
    }
}
