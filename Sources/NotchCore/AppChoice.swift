import Foundation

/// Which apps' agents are shown, and which app has a button on the front page.
public struct AppChoice: Codable, Equatable, Sendable {
    /// By name, as in `AgentPlace`. An app that turns up later is shown until it's switched off.
    public var hidden: Set<String> = []
    /// Nil until the user has chosen. Empty for no button.
    public var pinned: String?
    /// Terminals and editors in which an agent has run. All that are installed would be a long list of things to switch off.
    public var seen: [AgentPlace] = []

    public init() {}

    public func shown(_ sessions: [AgentSession]) -> [AgentSession] {
        hidden.isEmpty ? sessions : sessions.filter { !hidden.contains($0.place?.name ?? "") }
    }

    /// True if there was a new one.
    public mutating func add(_ sessions: [AgentSession]) -> Bool {
        let count = seen.count
        for place in sessions.compactMap(\.place) where !place.isAgentApp && !seen.contains(where: { $0.name == place.name }) { seen.append(place) }
        return seen.count != count
    }

    /// Those made for agents first.
    public func all(installed: [AgentPlace]) -> [AgentPlace] {
        installed + seen.filter { place in !installed.contains { $0.name == place.name } }.sorted { $0.name < $1.name }
    }

    /// `usual` is the one to begin with, if it's in use.
    public func button(among apps: [AgentPlace], usual: String?) -> AgentPlace? {
        guard let pinned else { return apps.first { $0.name == usual } ?? apps.first { $0.isAgentApp && !hidden.contains($0.name) } }
        return apps.first { $0.name == pinned }
    }
}
