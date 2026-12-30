import AppKit
import NotchCore
import SQLite3

/// Reads Conductor's own database. Strictly read-only; changes go through Conductor's links.
final class ConductorStore: @unchecked Sendable {
    struct Snapshot: Equatable, Sendable {
        var workspaces: [ConductorWorkspace] = []
        /// Chats that are doing something or need the user.
        var sessions: [AgentSession] = []
        /// Workspace ids by chat id, to open the right one.
        var owners: [String: String] = [:]
        /// Conductor's own chat ids, by the id used here.
        var chats: [String: String] = [:]
    }

    static let bundle = "com.conductor.app"
    private static let place = AgentPlace(bundle: bundle, name: "Conductor", path: NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle)?.path)
    private let file = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/com.conductor.app/conductor.db").path
    private var lastChange: timespec?
    private var last: Snapshot?

    var isInstalled: Bool { FileManager.default.fileExists(atPath: file) }

    /// Nil when nothing was written since the last call, or Conductor's data can't be read. Call on one queue.
    func loadIfChanged() -> Snapshot? {
        var info = stat()
        guard stat(file + "-wal", &info) == 0 || stat(file, &info) == 0 else { return nil }
        if let lastChange, lastChange.tv_sec == info.st_mtimespec.tv_sec, lastChange.tv_nsec == info.st_mtimespec.tv_nsec { return nil }
        guard let new = load() else { return nil }
        lastChange = info.st_mtimespec
        defer { last = new }
        return new == last ? nil : new
    }

    private func load() -> Snapshot? {
        var database: OpaquePointer?
        defer { sqlite3_close(database) }
        guard sqlite3_open_v2(file, &database, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK else { return nil }
        sqlite3_busy_timeout(database, 100)
        // The file is several gigabytes; this keeps what's held in memory small.
        sqlite3_exec(database, "PRAGMA cache_size = -256", nil, nil, nil)

        var result = Snapshot()
        let hasWorkspaces = rows(database, """
            SELECT w.id, COALESCE(NULLIF(w.workspace_name, ''), NULLIF(w.pr_title, ''), w.directory_name, w.branch, 'Workspace'),
                   COALESCE(NULLIF(r.display_name, ''), r.name, ''), COALESCE(r.root_path, ''), COALESCE(w.branch, ''),
                   COALESCE(w.workspace_path, ''), w.active_session_id, w.last_activity_at
            FROM workspaces w JOIN repos r ON r.id = w.project_id
            WHERE w.state != 'archived' AND COALESCE(r.hidden, 0) = 0
            """) { row in
            guard let id = row(0) else { return }
            result.workspaces.append(ConductorWorkspace(
                id: id, name: row(1) ?? "", repo: row(2) ?? "", repoPath: row(3) ?? "", branch: row(4) ?? "", path: row(5) ?? "",
                activeSession: row(6), lastActivity: row(7).flatMap(Self.date)))
        }
        guard hasWorkspaces else { return nil }
        let names = Dictionary(result.workspaces.map { ($0.id, $0) }) { first, _ in first }
        // Old errors stay in the table for good, so only recent ones count.
        _ = rows(database, """
            SELECT id, claude_session_id, workspace_id, status, updated_at FROM sessions
            WHERE status != 'idle' AND COALESCE(is_hidden, 0) = 0
              AND (status NOT IN ('error', 'waiting_for_usage') OR updated_at > strftime('%Y-%m-%dT%H:%M:%fZ', 'now', '-1 hour'))
            """) { row in
            guard let id = row(0), let owner = row(2), let workspace = names[owner] else { return }
            let (state, detail) = Conductor.state(row(3) ?? "")
            // Claude's own id where there is one: Claude Code's hooks report the same chat under it.
            let key = row(1) ?? id
            result.sessions.append(AgentSession(id: key, cwd: "/" + workspace.name.replacingOccurrences(of: "/", with: "∕"), state: state,
                                                detail: detail, since: row(4).flatMap(Self.date) ?? Date(), place: Self.place))
            result.owners[key] = owner
            result.chats[key] = id
        }
        return result
    }

    private func rows(_ database: OpaquePointer?, _ sql: String, _ body: ((Int32) -> String?) -> Void) -> Bool {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK else { return false }
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: body { index in sqlite3_column_text(statement, index).map { String(cString: $0) } }
            case SQLITE_DONE: return true
            default: return false
            }
        }
    }

    private static func date(_ text: String) -> Date? {
        (try? Date(text, strategy: .iso8601.year().month().day().time(includingFractionalSeconds: true)))
            ?? (try? Date(text, strategy: .iso8601))
    }
}
