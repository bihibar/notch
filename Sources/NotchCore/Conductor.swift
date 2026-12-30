import Foundation

/// A Conductor workspace that hasn't been archived.
public struct ConductorWorkspace: Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var repo: String
    /// The repository's main folder, which is how Conductor's links name it.
    public var repoPath: String
    public var branch: String
    public var path: String
    public var activeSession: String?
    public var lastActivity: Date?

    public init(id: String, name: String, repo: String, repoPath: String, branch: String = "", path: String,
                activeSession: String? = nil, lastActivity: Date? = nil) {
        self.id = id
        self.name = name
        self.repo = repo
        self.repoPath = repoPath
        self.branch = branch
        self.path = path
        self.activeSession = activeSession
        self.lastActivity = lastActivity
    }
}

public enum Conductor {
    /// Opens a workspace, and one of its chats when given.
    public static func link(workspace: String, session: String? = nil) -> URL? {
        link("conductor://workspace?id=\(encode(workspace))" + (session.map { "&session=\(encode($0))" } ?? ""))
    }

    /// Opens Conductor's new-workspace form, filled in. The user still presses Create there.
    public static func link(newTask prompt: String?, repoPath: String) -> URL? {
        link("conductor://" + (prompt.map { "prompt=\(encode($0))&" } ?? "") + "path=\(encode(repoPath))")
    }

    /// Conductor's session status in this app's terms.
    public static func state(_ status: String) -> (state: AgentState, detail: String) {
        switch status {
        case "working", "cancelling": return (.working, "Working")
        case "waiting": return (.working, "Waiting on a background task")
        case "needs_user_input": return (.needsYou, "Has a question")
        case "needs_plan_response": return (.needsYou, "Has a plan to review")
        case "needs_user_permission": return (.needsYou, "Needs permission")
        case "error": return (.failed, "Stopped on an error")
        case "waiting_for_usage": return (.failed, "Out of usage")
        default: return (.idle, "Ready")
        }
    }

    /// Repositories in order of their latest activity, each with its workspaces, latest first.
    public static func grouped(_ workspaces: [ConductorWorkspace]) -> [(repo: String, workspaces: [ConductorWorkspace])] {
        let latest = workspaces.sorted { ($0.lastActivity ?? .distantPast, $1.id) > ($1.lastActivity ?? .distantPast, $0.id) }
        var order: [String] = [], groups: [String: [ConductorWorkspace]] = [:]
        for item in latest {
            if groups[item.repo] == nil { order.append(item.repo) }
            groups[item.repo, default: []].append(item)
        }
        return order.map { ($0, groups[$0] ?? []) }
    }

    /// Workspaces whose name, repository or branch has every word of the query. Spoken names rarely have the right punctuation.
    public static func search(_ query: String, in workspaces: [ConductorWorkspace]) -> [ConductorWorkspace] {
        let words = words(query)
        return workspaces.filter { item in
            let text = Self.words("\(item.name) \(item.repo) \(item.branch)").joined()
            return words.allSatisfy(text.contains)
        }
    }

    private static func words(_ text: String) -> [String] {
        text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    private static func link(_ text: String) -> URL? { URL(string: text) }

    private static func encode(_ text: String) -> String {
        text.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "-._~").union(.init(charactersIn: "a"..."z"))
            .union(.init(charactersIn: "A"..."Z")).union(.init(charactersIn: "0"..."9"))) ?? ""
    }
}
