import AppKit
import Darwin
import NotchCore

/// The one tab of a terminal an agent runs in. Terminals can be told to show it or to type into it, without coming to the front.
enum TerminalTab {
    static let apps: Set<String> = ["com.apple.Terminal", "com.googlecode.iterm2", ghostty]
    private static let ghostty = "com.mitchellh.ghostty"

    // Everything goes in as an argument, never as part of a script.
    private static func script(_ text: String, _ arguments: String...) async -> (ok: Bool, output: String) {
        await SystemPrompt.allowing { await Command.run("/usr/bin/osascript", ["-e", text] + arguments, timeout: 60) }
    }

    static func show(_ app: String, _ tty: String) async -> Bool {
        switch app {
        case ghostty:
            guard let id = await ghosttyTab(tty) else { return false }
            return await script("on run a\ntell application id \"\(ghostty)\" to focus (first terminal whose id is item 1 of a)\nend run", id).ok
        case "com.apple.Terminal":
            return await script("""
                on run a
                tell application id "com.apple.Terminal"
                repeat with w in windows
                repeat with t in tabs of w
                if tty of t is item 1 of a then
                set selected of t to true
                set index of w to 1
                return
                end if
                end repeat
                end repeat
                error "none"
                end tell
                end run
                """, tty).ok
        default:
            return await script("""
                on run a
                tell application id "com.googlecode.iterm2"
                repeat with w in windows
                repeat with t in tabs of w
                repeat with s in sessions of t
                if tty of s is item 1 of a then
                select w
                select t
                select s
                return
                end if
                end repeat
                end repeat
                end repeat
                error "none"
                end tell
                end run
                """, tty).ok
        }
    }

    /// The text first and Return after a moment. Together they'd count as something pasted, with a new line at its end.
    static func send(_ text: String, _ app: String, _ tty: String) async throws {
        let result: (ok: Bool, output: String)
        switch app {
        case ghostty:
            guard let id = await ghosttyTab(tty) else { throw ToolError("Its tab in Ghostty wasn't found, so nothing was sent.") }
            result = await script("""
                on run a
                tell application id "\(ghostty)"
                set t to first terminal whose id is item 1 of a
                input text (item 2 of a) to t
                delay 0.25
                send key "enter" to t
                end tell
                end run
                """, id, text)
        case "com.apple.Terminal":
            result = await script("""
                on run a
                tell application id "com.apple.Terminal"
                repeat with w in windows
                repeat with t in tabs of w
                if tty of t is item 1 of a then
                do script (item 2 of a) in t
                delay 0.25
                do script "" in t
                return
                end if
                end repeat
                end repeat
                error "none"
                end tell
                end run
                """, tty, text)
        default:
            result = await script("""
                on run a
                tell application id "com.googlecode.iterm2"
                repeat with w in windows
                repeat with t in tabs of w
                repeat with s in sessions of t
                if tty of s is item 1 of a then
                tell s to write text (item 2 of a) newline NO
                delay 0.25
                tell s to write text ""
                return
                end if
                end repeat
                end repeat
                end repeat
                error "none"
                end tell
                end run
                """, tty, text)
        }
        guard result.ok else {
            // -1743: the user said no when macOS asked.
            if result.output.contains("-1743") { throw ToolError("Allow Notch to control the terminal in System Settings, under Automation.") }
            throw ToolError("The terminal didn't take it, so nothing was sent.")
        }
    }

    /// Ghostty doesn't say which tab has which tty. So the tab gets a name of its own for a moment, by way of the tty, and is found by it.
    private static func ghosttyTab(_ tty: String) async -> String? {
        // Not `tab`: inside Ghostty that's one of its tabs.
        let list = "tell application id \"\(ghostty)\"\nset r to \"\"\nrepeat with t in terminals\nset r to r & (id of t) & (character id 9) & (name of t) & linefeed\nend repeat\nreturn r\nend tell"
        func tabs() async -> [String: String] {
            Dictionary(await script(list).output.split(separator: "\n").compactMap { line in
                let parts = line.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false)
                return parts.count == 2 ? (String(parts[0]), String(parts[1])) : nil
            }) { first, _ in first }
        }
        let before = await tabs()
        if before.count == 1 { return before.keys.first }
        let mark = "notch-\(UUID().uuidString.prefix(8))"
        // An agent at work names its tab itself, all the time.
        for _ in 0..<4 {
            name(tty, mark)
            if let id = await tabs().first(where: { $0.value.contains(mark) })?.key {
                name(tty, before[id] ?? "")
                return id
            }
        }
        return nil
    }

    private static func name(_ tty: String, _ title: String) {
        guard tty.hasPrefix("/dev/tty") else { return }
        let file = open(tty, O_WRONLY | O_NOCTTY | O_NONBLOCK)
        guard file >= 0 else { return }
        defer { close(file) }
        let bytes = Array("\u{1B}]2;\(title.filter { !$0.isNewline && $0.unicodeScalars.allSatisfy { $0.value >= 32 && $0.value != 127 } })\u{07}".utf8)
        _ = write(file, bytes, bytes.count)
    }
}
