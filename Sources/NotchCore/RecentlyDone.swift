import Foundation

/// What's shown beside the notch stays there while it goes on or needs the user. Something that's done is only news for a moment.
public struct RecentlyDone: Sendable {
    public static let stay = 8.0
    /// When each was first seen to be done. Some agents are only looked at every few seconds, and theirs should be seen as long as the others'.
    private var seen: [String: (since: Date, at: Date)] = [:]

    public init() {}

    /// The sessions to show, and when that changes by itself.
    public mutating func shown(_ sessions: [AgentSession], now: Date) -> (sessions: [AgentSession], until: Date?) {
        let done = sessions.filter { $0.state == .done }, ids = Set(done.map(\.id))
        seen = seen.filter { ids.contains($0.key) }
        for session in done where seen[session.id]?.since != session.since {
            // Done long ago, and only found now: Notch has just started.
            seen[session.id] = (session.since, now.timeIntervalSince(session.since) < 30 ? now : .distantPast)
        }
        let fresh = seen.filter { now.timeIntervalSince($0.value.at) < Self.stay }
        return (sessions.filter { $0.state != .idle && ($0.state != .done || fresh[$0.id] != nil) },
                fresh.values.map { $0.at.addingTimeInterval(Self.stay) }.min())
    }
}
