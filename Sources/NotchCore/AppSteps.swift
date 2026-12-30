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

/// Rules for using other apps. When unsure, the user is asked.
public enum AppRules {
    /// Places where a few keystrokes could run anything, reveal secrets or approve things in the user's name.
    public static func isOffLimits(_ bundle: String) -> Bool {
        ["com.apple.Terminal", "com.googlecode.iterm2", "dev.warp.", "com.mitchellh.ghostty", "net.kovidgoyal.kitty", "org.alacritty",
         "io.alacritty", "com.github.wez", "co.zeit.hyper", "com.apple.keychainaccess", "com.apple.Passwords", "com.1password.",
         "com.agilebits.", "com.bitwarden.", "com.lastpass.", "com.dashlane.", "com.apple.systempreferences", "com.apple.ScriptEditor2",
         "com.apple.Automator", "com.apple.shortcuts", "com.anthropic.claude", "com.bihibar.notch", "com.apple.SecurityAgent"]
            .contains { bundle.lowercased().hasPrefix($0.lowercased()) }
    }

    /// Pressing something with this label could send, spend, delete or agree to something.
    public static func needsApproval(pressing label: String) -> Bool {
        let words = Set(label.lowercased().split { !$0.isLetter }.map(String.init))
        return !words.isDisjoint(with: [
            "send", "post", "publish", "submit", "share", "reply", "tweet", "comment", "invite", "call", "join", "delete", "remove", "trash",
            "erase", "discard", "clear", "archive", "leave", "buy", "pay", "purchase", "order", "checkout", "subscribe", "transfer",
            "donate", "book", "confirm", "accept", "agree", "allow", "approve", "authorize", "grant", "install", "run", "merge", "deploy",
            "sign", "log", "logout", "yes", "ok", "continue", "done", "save", "create", "apply",
        ])
    }

    /// Return in a search box only looks something up. Anywhere else it may send. An address bar doesn't count: a web address can
    /// carry private text to whoever runs the site.
    public static func isSearch(role: String, subrole: String, label: String) -> Bool {
        if subrole == "AXSearchField" { return true }
        let words = Set(label.lowercased().split { !$0.isLetter }.map(String.init))
        return ["AXTextField", "AXComboBox", "AXTextArea"].contains(role)
            && !words.isDisjoint(with: ["search", "find", "filter", "jump", "switcher"]) && words.isDisjoint(with: ["message", "reply", "address", "url", "location"])
    }

    /// Whether a key could set something off. Buttons in focus are pressed by Space and Return.
    public static func needsApproval(key: String, modifiers: Set<String>, role: String, subrole: String, label: String) -> Bool {
        switch key {
        case "return", "enter": return !isSearch(role: role, subrole: subrole, label: label)
        case "space": return !["AXTextField", "AXComboBox", "AXTextArea"].contains(role)
        case "delete": return modifiers.contains("command") || !["AXTextField", "AXComboBox", "AXTextArea"].contains(role)
        // Pasting could put a private clipboard somewhere, or a line break that sends.
        case "v": return modifiers.contains("command")
        default: return false
        }
    }
}
