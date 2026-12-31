import AppKit
import Darwin
import NotchCore
import SQLite3

/// Finds agents that don't tell the app about themselves. Codex, OpenCode and T3 Code write down what they're doing. Any other is found by
/// its process, and is at work while its terminal keeps changing. Nothing has to be set up in them. Also knows which app each agent runs in. Call on one queue.
final class OtherAgents: @unchecked Sendable {
    private struct Running { var pid: pid_t; var parent: pid_t; var name: String; var start: Date; var terminal: dev_t; var agent: String?; var isInEditor: Bool }

    private static let home = NSHomeDirectory()
    private let openCode = home + "/.local/share/opencode/opencode.db", t3 = home + "/.t3/userdata/statev2.sqlite"
    /// Which agent each process is, if any. Never changes while it runs.
    private var kinds: [pid_t: (start: Date, agent: String?, isInEditor: Bool)] = [:]
    private var watched: [pid_t: (state: AgentState, since: Date, work: UInt64, at: Date, drawn: timespec)] = [:]
    private var places: [pid_t: AgentPlace?] = [:]
    private var logs: [String: (start: CodexLog.Start, size: UInt64, state: AgentState, since: Date)] = [:]
    private var read: [String: (change: timespec, rows: [[String?]])] = [:]

    /// `sessions` with the apps they run in, and the others.
    func complete(_ sessions: [AgentSession]) -> [AgentSession] {
        let running = running()
        var all = sessions.map { session in
            var session = session
            session.place = session.pid.flatMap(place)
            return session
        }
        all += codex(running) + openCode(running)
        // These two know more about their own agents than can be seen from outside.
        all.removeAll { $0.place?.isAgentApp == true && ($0.place?.name == "T3 Code" || ($0.agent != nil && $0.place?.name == "Conductor")) }
        all += t3(running)
        all += others(running, known: Set(all.compactMap(\.pid)))
        let pids = Set(all.compactMap(\.pid))
        places = places.filter { pids.contains($0.key) }
        return all.sortedForDisplay()
    }

    // MARK: Codex

    private func codex(_ running: [Running]) -> [AgentSession] {
        var found: [AgentSession] = [], open = Set<String>()
        for process in running where process.name == "codex" {
            for path in Self.openLogs(process.pid) where open.insert(path).inserted {
                guard let log = log(path), !log.start.isSubagent else { continue }
                found.append(AgentSession(id: log.start.id, cwd: log.start.cwd, state: log.state, detail: Self.detail(log.state), since: log.since,
                                          pid: process.pid, agent: "Codex", place: place(process.pid)))
            }
        }
        logs = logs.filter { open.contains($0.key) }
        return found
    }

    private func log(_ path: String) -> (start: CodexLog.Start, size: UInt64, state: AgentState, since: Date)? {
        guard let file = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? file.close() }
        guard let size = try? file.seekToEnd() else { return nil }
        var log = logs[path]
        if let log, log.size == size { return log }
        if log == nil {
            try? file.seek(toOffset: 0)
            guard let first = try? file.read(upToCount: 512 << 10)?.split(separator: 0x0A, maxSplits: 1).first, let start = CodexLog.start(first) else { return nil }
            log = (start, 0, .idle, Date())
        }
        // Only what's new, from a little earlier, since a line may have been half written.
        let from = max(log!.size, 1 << 20) - (1 << 20)
        try? file.seek(toOffset: log!.size == 0 ? size - min(size, 1 << 20) : min(from, size))
        if let end = try? file.readToEnd(), let last = CodexLog.state(end) { (log!.state, log!.since) = last }
        log!.size = size
        logs[path] = log
        return log
    }

    /// The session files a process has open, which are the sessions it's running.
    private static func openLogs(_ pid: pid_t) -> [String] {
        let size = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard size > 0 else { return [] }
        var files = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(size) / MemoryLayout<proc_fdinfo>.stride)
        let used = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &files, size)
        return files.prefix(max(0, Int(used)) / MemoryLayout<proc_fdinfo>.stride).compactMap { file in
            guard file.proc_fdtype == UInt32(PROX_FDTYPE_VNODE) else { return nil }
            var info = vnode_fdinfowithpath()
            guard proc_pidfdinfo(pid, file.proc_fd, PROC_PIDFDVNODEPATHINFO, &info, Int32(MemoryLayout.size(ofValue: info))) > 0 else { return nil }
            let path = withUnsafeBytes(of: info.pvip.vip_path) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            return path.contains("/rollout-") && path.hasSuffix(".jsonl") ? path : nil
        }
    }

    // MARK: OpenCode

    private func openCode(_ running: [Running]) -> [AgentSession] {
        let processes = running.filter { $0.name == "opencode" }
        guard let first = processes.map(\.start).min() else { return [] }
        let rows = rows(openCode, "SELECT id, directory, time_busy, time_idle, idle_outcome, time_updated FROM session_v2 WHERE parent_id IS NULL AND time_archived IS NULL ORDER BY time_updated DESC LIMIT 30")
        return rows.compactMap { row in
            guard let id = row[0], let folder = row[1], let updated = row[5].flatMap(Double.init), updated / 1000 >= first.timeIntervalSince1970,
                  let (state, since) = OpenCode.state(busy: row[2].flatMap(Double.init), idle: row[3].flatMap(Double.init), outcome: row[4]) else { return nil }
            // One process can hold several sessions, and one of its own can run in the background for all of them.
            let owner = processes.first { Self.folder($0.pid) == folder && place($0.pid) != nil } ?? processes.first { place($0.pid) != nil } ?? processes[0]
            return AgentSession(id: id, cwd: folder, state: state, detail: Self.detail(state), since: since, pid: owner.pid, agent: "OpenCode", place: place(owner.pid))
        }
    }

    private static func folder(_ pid: pid_t) -> String? {
        var info = proc_vnodepathinfo()
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, Int32(MemoryLayout.size(ofValue: info))) > 0 else { return nil }
        return withUnsafeBytes(of: info.pvi_cdir.vip_path) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }

    // MARK: T3 Code

    private func t3(_ running: [Running]) -> [AgentSession] {
        guard let app = running.first(where: { $0.name.hasPrefix("T3 Code") && place($0.pid) != nil }) ?? running.first(where: { $0.name == "t3" }) else { return [] }
        let rows = rows(t3, """
            SELECT t.thread_id, COALESCE(p.title, t.title), r.status, COALESCE(r.completed_at, r.requested_at),
                   (SELECT COUNT(*) FROM orchestration_v2_projection_runtime_requests q WHERE q.thread_id = t.thread_id AND q.status = 'pending'), t.title
            FROM orchestration_v2_projection_threads t
            JOIN orchestration_v2_projection_runs r ON r.thread_id = t.thread_id
             AND r.ordinal = (SELECT MAX(ordinal) FROM orchestration_v2_projection_runs WHERE thread_id = t.thread_id)
            LEFT JOIN projection_projects p ON p.project_id = t.project_id
            WHERE t.archived_at IS NULL AND t.deleted_at IS NULL
            ORDER BY r.requested_at DESC LIMIT 30
            """)
        return rows.compactMap { row in
            guard let id = row[0], let state = T3Code.state(run: row[2] ?? "", requests: row[4].flatMap(Int.init) ?? 0) else { return nil }
            let since = row[3].flatMap(AgentTime.date) ?? Date()
            // Threads stay in the list for good. One that's been over for an hour isn't running anymore.
            if state != .working, state != .needsYou, Date().timeIntervalSince(since) > 3600 { return nil }
            let name = (row[1] ?? "Thread").replacingOccurrences(of: "/", with: "∕")
            var session = AgentSession(id: id, cwd: "/" + name, state: state, detail: row[5] ?? Self.detail(state), since: since,
                                       place: place(app.pid) ?? AgentPlace(name: "T3 Code", isAgentApp: true))
            session.title = row[5]
            return session
        }
    }

    // MARK: Any other

    private func others(_ running: [Running], known: Set<pid_t>) -> [AgentSession] {
        let terminals = Set(known.compactMap { Self.info($0)?.kp_eproc.e_tdev }.filter { $0 != -1 }), pids = Set(running.filter { $0.agent != nil }.map(\.pid))
        let found = running.filter { process in
            guard process.agent != nil, !known.contains(process.pid), !terminals.contains(process.terminal) || process.terminal == -1 else { return false }
            // The outermost of several with one job.
            guard !pids.contains(process.parent), process.parent != getpid() else { return false }
            guard process.terminal != -1 || process.isInEditor else { return false }
            return place(process.pid)?.isAgentApp != true
        }
        guard !found.isEmpty else { watched = [:]; return [] }
        let now = Date()
        var busy = Set<pid_t>(), typing = Set<pid_t>(), changing: [(pid_t, String, timespec)] = [], drawn: [pid_t: timespec] = [:]
        for process in found {
            if process.terminal == -1 {
                let work = Self.work(process.pid)
                if let last = watched[process.pid], work > last.work, Double(work - last.work) / 1e9 > 0.05 * now.timeIntervalSince(last.at) { busy.insert(process.pid) }
                continue
            }
            guard let path = devname(process.terminal, S_IFCHR).map({ "/dev/" + String(cString: $0) }), let times = Self.times(path) else { continue }
            drawn[process.pid] = times.st_mtimespec
            if Self.age(times.st_atimespec, now) < 2 { typing.insert(process.pid) } else if Self.age(times.st_mtimespec, now) < 2 {
                // It was at work a moment ago and has drawn since, so there's no need to wait and see.
                if let last = watched[process.pid], last.state == .working, now.timeIntervalSince(last.at) < 20, Self.differ(last.drawn, times.st_mtimespec) { busy.insert(process.pid) } else { changing.append((process.pid, path, times.st_mtimespec)) }
            }
        }
        // One change can be anything. An agent at work keeps drawing.
        if !changing.isEmpty { usleep(700_000) }
        for (pid, path, before) in changing where Self.times(path).map({ Self.differ($0.st_mtimespec, before) }) == true { busy.insert(pid) }
        let old = watched
        watched = [:]
        return found.map { process in
            let last = old[process.pid]
            let state: AgentState = busy.contains(process.pid) ? .working : typing.contains(process.pid) ? last?.state ?? .idle : last?.state == .working ? .done : last?.state ?? .idle
            let since = last?.state == state ? last!.since : last == nil && state == .idle ? process.start : now
            watched[process.pid] = (state, since, process.terminal == -1 ? Self.work(process.pid) : 0, now, drawn[process.pid] ?? timespec())
            return AgentSession(id: "process-\(process.pid)", cwd: Self.folder(process.pid) ?? "", state: state, detail: Self.detail(state), since: since,
                                pid: process.pid, agent: process.agent, place: place(process.pid))
        }
    }

    private static func times(_ path: String) -> stat? {
        var info = stat()
        return stat(path, &info) == 0 ? info : nil
    }

    private static func differ(_ one: timespec, _ other: timespec) -> Bool { one.tv_sec != other.tv_sec || one.tv_nsec != other.tv_nsec }

    private static func age(_ time: timespec, _ now: Date) -> Double { now.timeIntervalSince1970 - Double(time.tv_sec) - Double(time.tv_nsec) / 1e9 }

    /// Processor time so far, in nanoseconds.
    private static func work(_ pid: pid_t) -> UInt64 {
        var info = rusage_info_v2(), base = mach_timebase_info_data_t()
        let ok = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V2, $0) } }
        mach_timebase_info(&base)
        return ok == 0 ? (info.ri_user_time + info.ri_system_time) * UInt64(base.numer) / UInt64(max(1, base.denom)) : 0
    }

    // MARK: Shared

    private static func detail(_ state: AgentState) -> String {
        switch state {
        case .idle: return "Ready"
        case .working: return "Working"
        case .needsYou: return "Needs your answer"
        case .done: return "Finished"
        case .failed: return "Ran into a problem"
        }
    }

    /// The nearest app around a process.
    private func place(_ pid: pid_t) -> AgentPlace? {
        if let known = places[pid] { return known }
        var next = pid, found: AgentPlace?
        for _ in 0..<12 where next > 1 && found == nil {
            if let app = NSRunningApplication(processIdentifier: next), app.activationPolicy == .regular, let name = app.localizedName {
                found = AgentPlace(bundle: app.bundleIdentifier ?? "", name: name, path: app.bundleURL?.path)
            }
            next = Self.info(next)?.kp_eproc.e_ppid ?? 0
        }
        places[pid] = .some(found)
        return found
    }

    private static func info(_ pid: pid_t) -> kinfo_proc? {
        var info = kinfo_proc(), size = MemoryLayout<kinfo_proc>.stride, name = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        return sysctl(&name, 4, &info, &size, nil, 0) == 0 && size > 0 ? info : nil
    }

    private func running() -> [Running] {
        var name = [CTL_KERN, KERN_PROC, KERN_PROC_UID, Int32(bitPattern: getuid())], size = 0
        guard sysctl(&name, 4, nil, &size, nil, 0) == 0 else { return [] }
        size += 32 * MemoryLayout<kinfo_proc>.stride
        var all = [kinfo_proc](repeating: kinfo_proc(), count: size / MemoryLayout<kinfo_proc>.stride)
        guard sysctl(&name, 4, &all, &size, nil, 0) == 0 else { return [] }
        let old = kinds
        kinds = [:]
        return all.prefix(size / MemoryLayout<kinfo_proc>.stride).compactMap { process in
            let name = withUnsafeBytes(of: process.kp_proc.p_comm) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            let pid = process.kp_proc.p_pid, isT3 = name == "t3" || name.hasPrefix("T3 Code")
            guard isT3 || AgentProgram.isInterpreter(name) || AgentProgram.name(process: name) != nil else { return nil }
            let start = Date(timeIntervalSince1970: Double(process.kp_proc.p_un.__p_starttime.tv_sec))
            var kind = old[pid]
            if kind?.start != start {
                let arguments = isT3 ? [] : Self.arguments(pid)
                kind = (start, AgentProgram.name(process: name, arguments: arguments), AgentProgram.isInEditor(arguments))
            }
            kinds[pid] = kind
            guard isT3 || kind?.agent != nil else { return nil }
            return Running(pid: pid, parent: process.kp_eproc.e_ppid, name: name, start: start, terminal: process.kp_eproc.e_tdev, agent: kind?.agent, isInEditor: kind?.isInEditor ?? false)
        }
    }

    private static func arguments(_ pid: pid_t) -> [String] {
        var name = [CTL_KERN, KERN_PROCARGS2, pid], size = 0
        guard sysctl(&name, 3, nil, &size, nil, 0) == 0, size > 4 else { return [] }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctl(&name, 3, &bytes, &size, nil, 0) == 0 else { return [] }
        let count = bytes.withUnsafeBytes { Int($0.loadUnaligned(as: Int32.self)) }
        // The program's path and some padding come before the arguments, and the environment after them.
        var rest = bytes.prefix(size).dropFirst(4)
        rest = rest.drop { $0 != 0 }.drop { $0 == 0 }
        return rest.split(separator: 0, maxSplits: count, omittingEmptySubsequences: false).prefix(count).map { String(decoding: $0, as: UTF8.self) }
    }

    /// Asked again only once something was written.
    private func rows(_ file: String, _ sql: String) -> [[String?]] {
        var info = stat()
        guard stat(file + "-wal", &info) == 0 || stat(file, &info) == 0 else { return [] }
        if let last = read[file], last.change.tv_sec == info.st_mtimespec.tv_sec, last.change.tv_nsec == info.st_mtimespec.tv_nsec { return last.rows }
        var database: OpaquePointer?, statement: OpaquePointer?
        defer { sqlite3_finalize(statement); sqlite3_close(database) }
        guard sqlite3_open_v2(file, &database, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK else { return read[file]?.rows ?? [] }
        sqlite3_busy_timeout(database, 100)
        sqlite3_exec(database, "PRAGMA cache_size = -256", nil, nil, nil)
        // Versions of it that keep things differently just don't show up.
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK else { return [] }
        var rows: [[String?]] = [], status = sqlite3_step(statement)
        while status == SQLITE_ROW {
            rows.append((0..<sqlite3_column_count(statement)).map { index in sqlite3_column_text(statement, index).map { String(cString: $0) } })
            status = sqlite3_step(statement)
        }
        guard status == SQLITE_DONE else { return read[file]?.rows ?? [] }
        read[file] = (info.st_mtimespec, rows)
        return rows
    }
}
