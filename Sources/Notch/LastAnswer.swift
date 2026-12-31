import Foundation
import NotchCore
import SQLite3

/// What an agent said last, from wherever its app keeps that. Only ever read.
enum LastAnswer {
    private static let home = FileManager.default.homeDirectoryForCurrentUser

    /// Reads files, so not on the main thread. `chat` is Conductor's own id for it.
    static func find(_ session: AgentSession, chat: String?) -> String? {
        if let chat, let text = conductor(chat) { return text }
        switch session.agent {
        case nil where session.place?.name == "T3 Code": return t3(session.id)
        case nil, "Claude Code": return ChatLog.lastMessage(session: session.id, projects: home.appendingPathComponent(".claude/projects", isDirectory: true))
        case "Codex": return codex(session.id)
        case "OpenCode": return openCode(session.id)
        default: return nil
        }
    }

    /// The same for every kind of agent in it, in the form Claude Code uses.
    private static func conductor(_ chat: String) -> String? {
        let rows = rows("Library/Application Support/com.conductor.app/conductor.db", """
            SELECT content FROM session_messages WHERE session_id = ? AND cancelled_at IS NULL AND role = 'assistant' AND length(content) < 200000
            ORDER BY rowid DESC LIMIT 60
            """, chat)
        return ChatLog.lastMessage(in: Data(rows.reversed().map { $0.replacingOccurrences(of: "\n", with: " ") }.joined(separator: "\n").utf8))
    }

    private static func t3(_ thread: String) -> String? {
        let rows = rows(".t3/userdata/statev2.sqlite", """
            SELECT json_extract(payload_json, '$.text') FROM orchestration_v2_projection_messages
            WHERE thread_id = ? AND role = 'assistant' ORDER BY created_at DESC LIMIT 8
            """, thread)
        return rows.map(trimmed).first { !$0.isEmpty }
    }

    private static func openCode(_ session: String) -> String? {
        let rows = rows(".local/share/opencode/opencode.db", """
            SELECT json_extract(p.data, '$.text') FROM session_part p JOIN session_message m ON m.id = p.message_id
            WHERE p.session_id = ? AND p.type = 'text' AND m.type = 'assistant' ORDER BY m.seq DESC, p.ordinal DESC LIMIT 8
            """, session)
        return rows.map(trimmed).first { !$0.isEmpty }
    }

    /// Its logs are in a folder for each day, and named after the session.
    private static func codex(_ session: String) -> String? {
        let folder = home.appendingPathComponent(".codex/sessions"), files = FileManager.default
        func inside(_ url: URL) -> [URL] {
            ((try? files.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)) ?? []).sorted { $0.lastPathComponent > $1.lastPathComponent }
        }
        for day in inside(folder).lazy.flatMap(inside).flatMap(inside) {
            guard let file = inside(day).first(where: { $0.lastPathComponent.hasSuffix(session + ".jsonl") }) else { continue }
            guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
            defer { try? handle.close() }
            guard let size = try? handle.seekToEnd() else { return nil }
            for part in [UInt64(200_000), 2_000_000] {
                try? handle.seek(toOffset: size > part ? size - part : 0)
                if let data = try? handle.readToEnd(), let text = ChatLog.lastCodexMessage(in: data) { return text }
                if size <= part { break }
            }
            return nil
        }
        return nil
    }

    private static func trimmed(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    private static func rows(_ file: String, _ sql: String, _ id: String) -> [String] {
        var database: OpaquePointer?, statement: OpaquePointer?
        defer { sqlite3_finalize(statement); sqlite3_close(database) }
        guard sqlite3_open_v2(home.appendingPathComponent(file).path, &database, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK else { return [] }
        sqlite3_busy_timeout(database, 100)
        sqlite3_exec(database, "PRAGMA cache_size = -256", nil, nil, nil)
        // Versions of an app that keep things differently just have nothing to show.
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK else { return [] }
        sqlite3_bind_text(statement, 1, id, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        var rows: [String] = []
        while sqlite3_step(statement) == SQLITE_ROW { if let text = sqlite3_column_text(statement, 0) { rows.append(String(cString: text)) } }
        return rows
    }
}
