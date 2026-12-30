import Foundation

/// One Claude Code hook call, as read from the hook's stdin.
public struct HookEvent {
    public var name: String
    public var sessionID: String
    public var cwd: String
    public var agentID: String?
    public var toolName: String?
    public var toolInput: [String: Any]
    public var notificationType: String?
    public var source: String?
    public var error: String?

    public init?(json data: Data) {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let name = object["hook_event_name"] as? String,
              let sessionID = object["session_id"] as? String, !sessionID.isEmpty
        else { return nil }
        self.name = name
        self.sessionID = sessionID
        cwd = object["cwd"] as? String ?? ""
        agentID = object["agent_id"] as? String
        toolName = object["tool_name"] as? String
        toolInput = object["tool_input"] as? [String: Any] ?? [:]
        notificationType = object["notification_type"] as? String
        source = object["source"] as? String
        error = object["error"] as? String
    }

    /// Hook events the app listens to.
    public static let names = [
        "SessionStart", "UserPromptSubmit", "PreToolUse", "PermissionRequest", "PostToolUse",
        "PostToolUseFailure", "Notification", "Stop", "StopFailure", "Interrupt", "SessionEnd",
    ]

    /// Short text for what a tool call is doing. File contents and full commands are left out.
    var toolSummary: String {
        func file(_ key: String = "file_path") -> String {
            ((toolInput[key] as? String ?? "") as NSString).lastPathComponent
        }
        switch toolName ?? "" {
        case "Bash", "PowerShell":
            return toolInput["description"] as? String ?? "Running a command"
        case "Read": return "Reading \(file())"
        case "Edit", "MultiEdit", "Write": return "Editing \(file())"
        case "NotebookEdit": return "Editing \(file("notebook_path"))"
        case "Grep", "Glob": return "Searching files"
        case "WebFetch", "WebSearch": return "Searching the web"
        case "Agent", "Task": return "Running a subagent"
        case "": return "Working"
        case let tool where tool.hasPrefix("mcp__"):
            return "Using " + (tool.components(separatedBy: "__").last ?? tool)
        case let tool: return "Using \(tool)"
        }
    }
}

extension AgentSession {
    /// The session after `event`, or nil if the session is over.
    public static func reduce(_ current: AgentSession?, _ event: HookEvent, now: Date) -> AgentSession? {
        if event.name == "SessionEnd" { return nil }

        var session = current ?? AgentSession(id: event.sessionID, cwd: event.cwd, since: now)
        // The project folder is where the session started, so a later `cd` doesn't rename it.
        if session.cwd.isEmpty { session.cwd = event.cwd }
        session.updatedAt = now

        func enter(_ state: AgentState, _ detail: String) {
            if session.state != state { session.since = now }
            session.state = state
            session.detail = detail
            session.waitingAgent = nil
            session.stateBeforeWait = nil
        }

        func wait(_ detail: String) {
            let before = session.stateBeforeWait ?? session.state
            enter(.needsYou, detail)
            session.waitingAgent = event.agentID
            session.stateBeforeWait = before
        }

        func progress(_ detail: String) {
            // Another agent carrying on doesn't mean the blocked one was answered.
            if session.state == .needsYou, session.waitingAgent != event.agentID { return }
            if event.agentID != nil {
                // Background subagents outlive the main turn; they shouldn't mark it as working,
                // because nothing would mark it finished again.
                let base = session.stateBeforeWait ?? session.state
                enter(base, base == .working ? detail : base == .done ? "Finished" : "Ready")
            } else {
                enter(.working, detail)
            }
        }

        switch event.name {
        case "SessionStart":
            // Compaction starts a "new" session in the middle of a turn.
            if event.source != "compact" { enter(.idle, "Ready") }
        case "UserPromptSubmit":
            enter(.working, "Thinking")
        case "PreToolUse":
            switch event.toolName {
            case "AskUserQuestion": wait("Has a question for you")
            case "ExitPlanMode": wait("Plan ready for review")
            default: progress(event.toolSummary)
            }
        case "PermissionRequest":
            switch event.toolName {
            case "AskUserQuestion": wait("Has a question for you")
            case "ExitPlanMode": wait("Plan ready for review")
            default: wait("Wants to use \(event.toolName ?? "a tool")")
            }
        case "PostToolUse", "PostToolUseFailure":
            progress("Thinking")
        case "Notification":
            if event.notificationType?.hasPrefix("elicitation_") == true,
               event.notificationType?.hasSuffix("_dialog") == true {
                wait("Needs your input")
            }
        case "Stop":
            enter(.done, "Finished")
        case "StopFailure":
            enter(.failed, (event.error ?? "error").replacingOccurrences(of: "_", with: " ").capitalizedFirst)
        case "Interrupt":
            enter(.idle, "Interrupted")
        default:
            break
        }
        return session
    }
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
