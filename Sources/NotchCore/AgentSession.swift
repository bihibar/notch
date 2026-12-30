import Foundation

public enum AgentState: String, Codable, Sendable {
    /// Open, nothing asked yet (or the last turn was interrupted).
    case idle
    case working
    /// Blocked until the user answers something.
    case needsYou
    /// Finished its turn.
    case done
    /// The turn ended on an API error.
    case failed
}

public struct AgentSession: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var cwd: String
    public var state: AgentState
    public var detail: String
    /// When `state` last changed.
    public var since: Date
    public var updatedAt: Date
    /// The agent's process, used to drop sessions that died without saying so.
    public var pid: Int32?
    /// "Codex" or "OpenCode". Claude Code when there's nothing here.
    public var agent: String?
    /// What its app calls the chat, where that's how to find it again.
    public var title: String?
    /// Looked up by the app, not by the hooks.
    public var place: AgentPlace?
    /// Which subagent is blocked, when it isn't the main agent.
    var waitingAgent: String?
    /// What to go back to once a blocked subagent continues.
    var stateBeforeWait: AgentState?

    public init(id: String, cwd: String, state: AgentState = .idle, detail: String = "Ready",
                since: Date, updatedAt: Date? = nil, pid: Int32? = nil, agent: String? = nil, place: AgentPlace? = nil) {
        self.id = id
        self.cwd = cwd
        self.state = state
        self.detail = detail
        self.since = since
        self.updatedAt = updatedAt ?? since
        self.pid = pid
        self.agent = agent
        self.place = place
    }

    public var name: String {
        let last = (cwd as NSString).lastPathComponent
        return last.isEmpty ? "Session" : last
    }
}

extension Array where Element == AgentSession {
    /// Most urgent first, then most recent.
    public func sortedForDisplay() -> [AgentSession] {
        func rank(_ state: AgentState) -> Int {
            switch state {
            case .needsYou: return 0
            case .failed: return 1
            case .working: return 2
            case .done: return 3
            case .idle: return 4
            }
        }
        return sorted {
            (rank($0.state), $1.since, $0.id) < (rank($1.state), $0.since, $1.id)
        }
    }
}
