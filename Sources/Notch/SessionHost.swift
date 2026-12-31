import AppKit
import NotchCore

/// Where a session's chat lives, and how to get there.
enum SessionHost: Equatable {
    /// `chat` is the app's own id for it.
    case claude(chat: String, title: String)
    case conductor(workspace: ConductorWorkspace, chat: String?)
    case terminal(bundle: String, tty: String)
    /// One of several chats in an app without links to them.
    case thread(pid_t, id: String, title: String)
    case other(pid_t)

    private static let claudeApp = "com.anthropic.claudefordesktop"

    /// Reads a few files, so not on the main thread.
    static func find(_ session: AgentSession) -> SessionHost? {
        if let title = session.title, !title.isEmpty, let app = running(session.place) { return .thread(app.processIdentifier, id: session.id, title: title) }
        var pid = session.pid ?? 0, tty = ""
        for _ in 0..<12 where pid > 1 {
            guard let parent = parent(of: pid) else { break }
            if tty.isEmpty { tty = parent.tty }
            if let app = NSRunningApplication(processIdentifier: pid), app.activationPolicy == .regular, let bundle = app.bundleIdentifier {
                if bundle == claudeApp, let chat = claudeChat(session.id) { return chat }
                if TerminalTab.apps.contains(bundle), !tty.isEmpty { return .terminal(bundle: bundle, tty: tty) }
                return .other(pid)
            }
            pid = parent.pid
        }
        if let app = running(session.place) { return .other(app.processIdentifier) }
        return session.agent == nil ? claudeChat(session.id) : nil
    }

    private static func running(_ place: AgentPlace?) -> NSRunningApplication? {
        place?.path.flatMap { path in NSWorkspace.shared.runningApplications.first { $0.bundleURL?.path == path } }
    }

    private static func parent(of pid: pid_t) -> (pid: pid_t, tty: String)? {
        var info = kinfo_proc(), size = MemoryLayout<kinfo_proc>.stride, name = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&name, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
        let device = info.kp_eproc.e_tdev
        return (info.kp_eproc.e_ppid, device == -1 ? "" : devname(device, S_IFCHR).map { "/dev/" + String(cString: $0) } ?? "")
    }

    /// The Claude app keeps a small file for each chat, with Claude Code's id for it inside.
    private static func claudeChat(_ id: String) -> SessionHost? {
        let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Claude/claude-code-sessions")
        guard let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil) else { return nil }
        for case let file as URL in files where file.pathExtension == "json" && file.lastPathComponent.hasPrefix("local_") {
            guard let data = try? Data(contentsOf: file), data.range(of: Data(id.utf8)) != nil,
                  let values = try? JSONSerialization.jsonObject(with: data) as? [String: Any], values["cliSessionId"] as? String == id,
                  let chat = values["sessionId"] as? String else { continue }
            return .claude(chat: chat, title: values["title"] as? String ?? "")
        }
        return nil
    }

    var name: String {
        switch self {
        case .claude: return "Claude"
        case .conductor: return "Conductor"
        case .terminal(let bundle, _): return NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first?.localizedName ?? "the terminal"
        case .thread(let pid, _, _), .other(let pid): return NSRunningApplication(processIdentifier: pid)?.localizedName ?? "its app"
        }
    }

    /// Whether a message can be put in its field, and checked before it's sent.
    var takesMessages: Bool {
        switch self {
        case .claude(_, let title): return !title.isEmpty
        case .conductor, .terminal, .thread: return true
        case .other: return false
        }
    }

    var app: NSRunningApplication? {
        let bundle: String
        switch self {
        case .claude: bundle = Self.claudeApp
        case .conductor: bundle = ConductorStore.bundle
        case .terminal(let id, _): bundle = id
        case .thread(let pid, _, _), .other(let pid): return NSRunningApplication(processIdentifier: pid)
        }
        return NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first
    }

    /// What the address of its page has in it. The first is also in links to it.
    var ids: [String] {
        switch self {
        case .claude(let chat, _): return [chat]
        case .conductor(let workspace, let chat): return [workspace.id] + [chat ?? workspace.activeSession].compactMap { $0 }
        case .thread(_, let id, _): return [id]
        case .terminal, .other: return []
        }
    }

    /// What it's listed as.
    var title: String? {
        switch self {
        case .claude(_, let title), .thread(_, _, let title): return title
        case .conductor, .terminal, .other: return nil
        }
    }

    private var link: URL? {
        switch self {
        case .claude(let chat, _):
            var link = URLComponents(string: "claude://code/continue")
            link?.queryItems = [URLQueryItem(name: "session", value: chat)]
            return link?.url
        case .conductor(let workspace, let chat): return Conductor.link(workspace: workspace.id, session: chat ?? workspace.activeSession)
        case .terminal, .thread, .other: return nil
        }
    }

    /// Opens its chat in its window without asking for the front. Apps may take that all the same.
    @MainActor func openBehind() -> Bool {
        guard let link, let place = app?.bundleURL else { return false }
        let options = NSWorkspace.OpenConfiguration()
        options.activates = false
        NSWorkspace.shared.open([link], withApplicationAt: place, configuration: options)
        return true
    }

    /// Brings its chat to the front.
    @MainActor func show() async {
        switch self {
        case .claude, .conductor: if let link { NSWorkspace.shared.open(link) }
        case .terminal(let bundle, let tty):
            _ = await TerminalTab.show(bundle, tty)
            app?.activate()
        case .thread(let pid, let id, let title):
            app?.activate()
            await Task.detached { if ChatWindow.find([id], in: pid) == nil, let row = ChatWindow.rows(id, name: title, in: pid).first { row.press() } }.value
        case .other: app?.activate()
        }
    }
}
