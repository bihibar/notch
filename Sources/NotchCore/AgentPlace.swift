import Foundation

/// The app an agent runs in.
public struct AgentPlace: Codable, Equatable, Hashable, Sendable {
    public var name: String
    /// Where the app is, for its icon.
    public var path: String?
    /// The app is about its agents, so its name says it all. In a terminal or an editor it also matters which agent it is.
    public var isAgentApp: Bool

    public init(name: String, path: String? = nil, isAgentApp: Bool = false) {
        self.name = name
        self.path = path
        self.isAgentApp = isAgentApp
    }

    public static let agentApps: Set<String> = ["com.anthropic.claudefordesktop", "com.conductor.app", "com.t3tools.t3code", "com.openai.codex", "com.openai.chat", "ai.opencode.desktop"]

    public init(bundle: String, name: String, path: String?) {
        // "T3 Code (Beta)" is still T3 Code.
        self.init(name: name.replacingOccurrences(of: #"\s*\((Beta|Alpha|Nightly|Dev|Preview)\)$"#, with: "", options: .regularExpression),
                  path: path, isAgentApp: Self.agentApps.contains(bundle))
    }
}

extension AgentSession {
    /// "Conductor", "T3 Code", or "Codex in Ghostty".
    public var label: String {
        let agent = agent ?? "Claude Code"
        guard let place else { return agent }
        return place.isAgentApp ? place.name : "\(agent) in \(place.name)"
    }

    public var stateName: String {
        switch state {
        case .idle: return "Idle"
        case .working: return "Working"
        case .needsYou: return "Needs you"
        case .done: return "Done"
        case .failed: return "Failed"
        }
    }
}

/// Agents that run in a terminal or an editor, by the name of their program.
public enum AgentProgram {
    static let names = [
        "claude": "Claude Code", "codex": "Codex", "opencode": "OpenCode", "gemini": "Gemini CLI", "cursor-agent": "Cursor", "amp": "Amp", "aider": "Aider", "goose": "Goose",
        "crush": "Crush", "droid": "Droid", "qwen": "Qwen Code", "copilot": "Copilot", "kiro-cli": "Kiro", "auggie": "Auggie", "grok": "Grok", "kimi": "Kimi", "cline": "Cline",
        "kilo": "Kilo Code", "kilocode": "Kilo Code", "vibe": "Mistral Vibe", "openhands": "OpenHands", "plandex": "Plandex", "pi": "Pi", "devin": "Devin", "forge": "Forge", "rovodev": "Rovo Dev",
        "claude-code-acp": "Claude Code", "claude-agent-acp": "Claude Code", "codex-acp": "Codex",
    ]
    static let interpreters: Set<String> = ["node", "bun", "deno", "python", "python3", "ruby", "uv"]

    /// Many are scripts, and then the process is called after what runs them.
    public static func isInterpreter(_ process: String) -> Bool { interpreters.contains(process.lowercased()) || process.lowercased().hasPrefix("python") }

    public static func name(process: String, arguments: [String] = []) -> String? {
        if let name = names[process] { return name }
        guard isInterpreter(process) else { return nil }
        // The script comes first, after the interpreter's own options.
        guard let script = arguments.dropFirst().first(where: { !$0.hasPrefix("-") }) else { return nil }
        let parts = script.split(separator: "/").map(String.init)
        guard let last = parts.last else { return nil }
        let file = last.replacingOccurrences(of: #"\.(m?js|cjs|ts|py)$"#, with: "", options: .regularExpression)
        if let name = names[file] { return name }
        // ".../node_modules/@google/gemini-cli/dist/index.js"
        guard let at = parts.lastIndex(of: "node_modules"), at + 1 < parts.count else { return nil }
        let package = parts[at + 1].hasPrefix("@") && at + 2 < parts.count ? parts[at + 2] : parts[at + 1]
        return names[package] ?? names[package.replacingOccurrences(of: #"-(cli|code|ai)$"#, with: "", options: .regularExpression)]
    }

    /// Runs inside an editor, which shows the conversation itself.
    public static func isInEditor(_ arguments: [String]) -> Bool { arguments.contains { $0.hasSuffix("acp") } }
}

/// Codex writes down each session as it goes, one JSON object per line.
public enum CodexLog {
    public struct Start: Equatable, Sendable {
        public var id: String
        public var cwd: String
        /// Started by another agent, which already stands for it.
        public var isSubagent: Bool
    }

    public static func start(_ line: Data) -> Start? {
        guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any], object["type"] as? String == "session_meta",
              let meta = object["payload"] as? [String: Any], let id = meta["id"] as? String else { return nil }
        let isSubagent = meta["thread_source"] as? String == "subagent" || (meta["source"] as? [String: Any])?["subagent"] != nil
        return Start(id: id, cwd: meta["cwd"] as? String ?? "", isSubagent: isSubagent)
    }

    /// The state after the last turn that began or ended in this part of the file. Nil if none did.
    public static func state(_ end: Data) -> (state: AgentState, since: Date)? {
        for line in end.split(separator: 0x0A).reversed() {
            // Looked for before parsing: a line can hold a whole file's text.
            guard line.count < 200_000, ["task_started", "task_complete", "turn_aborted"].contains(where: { line.range(of: Data($0.utf8)) != nil }),
                  let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any], object["type"] as? String == "event_msg",
                  let state = (object["payload"] as? [String: Any])?["type"].flatMap({ state(for: $0 as? String) }) else { continue }
            return (state, (object["timestamp"] as? String).flatMap(AgentTime.date) ?? Date())
        }
        return nil
    }

    private static func state(for type: String?) -> AgentState? {
        switch type {
        case "task_started": return .working
        case "task_complete": return .done
        case "turn_aborted": return .idle
        default: return nil
        }
    }
}

/// T3 Code runs several kinds of agents and keeps track of them all.
public enum T3Code {
    public static func state(run: String, requests: Int) -> AgentState? {
        if requests > 0 { return .needsYou }
        switch run {
        case "preparing", "queued", "starting", "running": return .working
        case "waiting": return .needsYou
        case "completed": return .done
        case "failed": return .failed
        case "interrupted", "cancelled": return .idle
        default: return nil
        }
    }
}

public enum OpenCode {
    /// Times in milliseconds, as OpenCode keeps them.
    public static func state(busy: Double?, idle: Double?, outcome: String?) -> (state: AgentState, since: Date)? {
        guard let busy else { return nil }
        guard let idle, idle >= busy else { return (.working, Date(timeIntervalSince1970: busy / 1000)) }
        let state: AgentState
        switch outcome {
        case "succeeded", nil: state = .done
        case let outcome? where outcome.contains("fail") || outcome.contains("error"): state = .failed
        default: state = .idle
        }
        return (state, Date(timeIntervalSince1970: idle / 1000))
    }
}

public enum AgentTime {
    public static func date(_ text: String) -> Date? {
        let format = ISO8601DateFormatter()
        format.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = format.date(from: text) { return date }
        format.formatOptions = [.withInternetDateTime]
        return format.date(from: text)
    }
}
