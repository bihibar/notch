import Foundation

/// The first steps with Notch: a short list of what it does once something is connected or allowed. A line is ticked when that's really
/// so, wherever it was done, and never because its button was pressed.
public enum Welcome {
    public enum Line: String, CaseIterable, Sendable { case ai, agents, dictation, ears, apps, login }
    /// `open` until the list is finished or put away. After that it comes only when it's asked for.
    public enum Stage: String, Sendable { case open, done }
    public enum Access: Sendable { case unasked, denied, allowed }
    /// Who could answer, by name.
    public enum AI: Equatable, Sendable { case unknown, missing, signedOut(String), connected(String) }

    /// One line as it's shown.
    public struct Step: Equatable, Sendable {
        public var title: String
        public var detail: String
        /// Nil when there's nothing to press: it's done, or the next move isn't a click.
        public var button: String?
        public var isDone = false
        /// Something is underway, and the detail says what.
        public var isWaiting = false
    }

    public struct Facts: Equatable, Sendable {
        public var ai = AI.unknown
        /// Only Claude Code has to be set up to be followed. The other agents are found as they are.
        public var hasClaudeCode = false
        public var followsAgents = false
        /// Its settings couldn't be changed.
        public var hasProblem = false
        /// macOS 26 and later.
        public var canDictate = false
        public var microphone = Access.unasked
        /// Apple's model for it isn't on this Mac yet.
        public var isPreparing = false
        public var isListening = false
        public var hasDictated = false
        /// What the try heard, while it's still news.
        public var heard: String?
        /// The better recognizer, which is too large to come with the app.
        public var hearsBetter = false
        public var isFetching = false
        public var usesApps = false
        public var opensAtLogin = false
        /// Pressed, and now it's the user's turn somewhere else.
        public var asked: Set<Line> = []

        public init() {}

        public var lines: [Line] {
            Line.allCases.filter { $0 == .agents ? hasClaudeCode : $0 == .dictation || $0 == .ears ? canDictate : true }
        }

        /// The one whose button stands out.
        public var next: Line? { lines.first { !step($0).isDone } }
        public var isFinished: Bool { next == nil }

        public func step(_ line: Line) -> Step {
            switch line {
            case .ai:
                let title = "Ask it anything"
                switch ai {
                case .connected(let name): return Step(title: title, detail: "\(name) answers", isDone: true)
                case .unknown: return Step(title: title, detail: "Looking for Claude and ChatGPT", isWaiting: true)
                case .missing: return Step(title: title, detail: "Needs Claude Code or Codex", button: "See how")
                case .signedOut(let name):
                    let isAsked = asked.contains(.ai)
                    return Step(title: title, detail: isAsked ? "Waiting for you to sign in" : "With your \(name) account", button: "Sign in", isWaiting: isAsked)
                }
            case .agents:
                let title = "See your coding agents"
                if followsAgents { return Step(title: title, detail: "Following Claude Code", isDone: true) }
                if hasProblem { return Step(title: title, detail: "Its settings couldn't be changed", button: "Try again") }
                return Step(title: title, detail: "Adds hooks to Claude Code's settings", button: "Follow")
            case .dictation:
                let title = "Type by talking"
                if hasDictated { return Step(title: title, detail: heard.map { "“\($0)”" } ?? "Hold 🌐 in any app", isDone: true) }
                switch microphone {
                case .unasked: return Step(title: title, detail: "Hold 🌐 in any app. Needs the microphone", button: "Allow")
                case .denied: return Step(title: title, detail: "The microphone is off for Notch", button: "Open Settings")
                case .allowed where isPreparing && !isListening: return Step(title: title, detail: "Getting ready, just this once", isWaiting: true)
                case .allowed: return isListening ? Step(title: title, detail: "Listening", isWaiting: true) : Step(title: title, detail: "Now hold 🌐 and say something")
                }
            case .ears:
                let title = "Understand you better"
                if hearsBetter { return Step(title: title, detail: "For dictation and calls", isDone: true) }
                if isFetching { return Step(title: title, detail: "Downloading 231 MB", isWaiting: true) }
                if asked.contains(.ears) { return Step(title: title, detail: "The download didn't finish", button: "Try again") }
                return Step(title: title, detail: "For dictation and calls. 231 MB, once", button: "Download")
            case .apps:
                let title = "Let it use other apps"
                if usesApps { return Step(title: title, detail: "It can type and click for you", isDone: true) }
                if asked.contains(.apps) { return Step(title: title, detail: "Turn it on under Accessibility", button: "Open Settings") }
                return Step(title: title, detail: "To type and click. Needs Accessibility", button: "Allow")
            case .login:
                let title = "Open at login"
                if opensAtLogin { return Step(title: title, detail: "It's here after a restart", isDone: true) }
                // macOS said no, which happens when it was turned off there before.
                if asked.contains(.login) { return Step(title: title, detail: "Turn it on under Login Items", button: "Open Settings") }
                return Step(title: title, detail: "So it's here after a restart", button: "Turn on")
            }
        }
    }

    /// Nobody who has used Notch before: no folder of its own, none of its hooks, nothing it saved. What macOS saves for every app doesn't count.
    public static func isNewcomer(hasFolder: Bool, hasHooks: Bool, saved: [String]) -> Bool {
        !hasFolder && !hasHooks && !saved.contains { !$0.hasPrefix("NS") && !$0.hasPrefix("Apple") && !$0.hasPrefix("com.apple.") }
    }

    /// Whether the panel opens on the list. Something that can't wait has the front page.
    public static func opens(_ stage: Stage, isUrgent: Bool) -> Bool { stage == .open && !isUrgent }
}
