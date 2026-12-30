import AppKit
import NotchCore

/// Where a session's chat lives, and how to get there.
enum SessionHost: Equatable {
    /// `chat` is the app's own id for it.
    case claude(chat: String, title: String)
    case conductor(workspace: ConductorWorkspace, chat: String?)
    case terminal(bundle: String, tty: String)
    case other(pid_t)

    private static let claudeApp = "com.anthropic.claudefordesktop"

    /// Reads a few files, so not on the main thread.
    static func find(_ session: AgentSession) -> SessionHost? {
        var pid = session.pid ?? 0, tty = ""
        for _ in 0..<12 where pid > 1 {
            guard let parent = parent(of: pid) else { break }
            if tty.isEmpty { tty = parent.tty }
            if let app = NSRunningApplication(processIdentifier: pid), app.activationPolicy == .regular, let bundle = app.bundleIdentifier {
                if bundle == claudeApp, let chat = claudeChat(session.id) { return chat }
                if ["com.apple.Terminal", "com.googlecode.iterm2"].contains(bundle), !tty.isEmpty { return .terminal(bundle: bundle, tty: tty) }
                return .other(pid)
            }
            pid = parent.pid
        }
        return claudeChat(session.id)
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
        case .terminal(let bundle, _): return bundle == "com.apple.Terminal" ? "Terminal" : "iTerm"
        case .other(let pid): return NSRunningApplication(processIdentifier: pid)?.localizedName ?? "its app"
        }
    }

    /// Whether a message can be put in its field, and checked before it's sent.
    var takesMessages: Bool {
        switch self {
        case .claude(_, let title): return !title.isEmpty
        case .conductor: return true
        case .terminal, .other: return false
        }
    }

    var app: NSRunningApplication? {
        let bundle: String
        switch self {
        case .claude: bundle = Self.claudeApp
        case .conductor: bundle = ConductorStore.bundle
        case .terminal(let id, _): bundle = id
        case .other(let pid): return NSRunningApplication(processIdentifier: pid)
        }
        return NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first
    }

    /// Brings its chat to the front.
    @MainActor func show() async {
        switch self {
        case .claude(let chat, _):
            var link = URLComponents(string: "claude://code/continue")
            link?.queryItems = [URLQueryItem(name: "session", value: chat)]
            if let url = link?.url { NSWorkspace.shared.open(url) }
        case .conductor(let workspace, let chat):
            if let url = Conductor.link(workspace: workspace.id, session: chat ?? workspace.activeSession) { NSWorkspace.shared.open(url) }
        case .terminal(let bundle, let tty):
            // The tty comes from the system and goes in as an argument, never as part of the script.
            let script = bundle == "com.apple.Terminal" ? """
                on run arguments
                tell application id "com.apple.Terminal"
                repeat with w in windows
                repeat with t in tabs of w
                if tty of t is item 1 of arguments then
                set selected of t to true
                set index of w to 1
                end if
                end repeat
                end repeat
                activate
                end tell
                end run
                """ : """
                on run arguments
                tell application id "com.googlecode.iterm2"
                repeat with w in windows
                repeat with t in tabs of w
                repeat with s in sessions of t
                if tty of s is item 1 of arguments then
                select w
                select t
                select s
                end if
                end repeat
                end repeat
                end repeat
                activate
                end tell
                end run
                """
            _ = await SystemPrompt.allowing { await Command.run("/usr/bin/osascript", ["-e", script, tty]) }
            app?.activate()
        case .other: app?.activate()
        }
    }
}
