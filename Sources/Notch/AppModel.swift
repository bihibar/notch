import AppKit
import NotchCore

@MainActor
final class AppModel: ObservableObject {
    @Published private(set) var sessions: [AgentSession] = []
    @Published private(set) var usage = SystemUsage()
    @Published private(set) var isConnected = false
    @Published private(set) var connectError: String?
    @Published private(set) var isExpanded = false
    /// Laid out open. Stays so after `isExpanded` ends, until it has gone from the screen.
    @Published var isDrawn = false
    @Published var isSolid = false
    /// Moves by bending the window, so the views themselves change at once.
    var bends = false
    @Published private(set) var timers: [Countdown] = []
    /// Timers that went off and haven't been dismissed.
    @Published private(set) var ringing: [Countdown] = []
    @Published private(set) var conductor = ConductorStore.Snapshot()
    @Published var page = Page.home
    /// Keeps the hooks in Claude Code's settings. On unless the user turns it off.
    @Published private(set) var connectsClaude = UserDefaults.standard.object(forKey: "connectsClaude") as? Bool ?? true
    let assistant = AssistantModel()
    let calls = CallsModel()
    /// Gives typing back to the app in use.
    var releaseKeyboard: () -> Void = {}

    enum Page { case home, conductor, settings, chat }

    /// Size of the physical notch (or of the stand-in on displays without one).
    @Published var notchSize = CGSize(width: 180, height: 32)
    /// Measured by the view, used to know when the pointer has left.
    var panelSize = CGSize.zero

    private let store = SessionStore()
    private let installer = HookInstaller(executable: Bundle.main.executablePath ?? CommandLine.arguments[0])
    private let sampler = UsageSampler()
    private let conductorStore = ConductorStore()
    private let samplerQueue = DispatchQueue(label: "usage", qos: .utility)
    private var watcher: DispatchSourceFileSystemObject?
    private var timer: Timer?
    private var ring: Timer?
    private var toolSocket: SocketServer?
    private lazy var actions = MacActions(model: self)
    private(set) lazy var memory = Memory(directory: store.directory.deletingLastPathComponent())

    /// What sits beside the notch. An agent that needs the user comes first, then a call being transcribed, then a running timer.
    enum BarItem: Equatable {
        case call(since: Date)
        case agents(AgentSession, count: Int)
        case timer(Countdown)
    }

    var barItem: BarItem? {
        let active = activeSessions
        if active.first?.state != .needsYou, case .transcribing(_, let since) = calls.phase { return .call(since: since) }
        if let first = active.first, first.state == .needsYou || timers.isEmpty { return .agents(first, count: active.count) }
        return timers.first.map(BarItem.timer)
    }

    var wingWidth: CGFloat {
        switch barItem {
        case nil: return 0
        case .agents: return 36
        case .call: return 48
        case .timer(let timer): return timer.end.timeIntervalSinceNow >= 3600 ? 72 : 56
        }
    }

    /// Sessions worth showing beside the notch.
    var activeSessions: [AgentSession] { allSessions.filter { $0.state != .idle } }

    /// Claude Code sessions, and Conductor's chats that they don't already cover.
    var allSessions: [AgentSession] {
        if conductor.sessions.isEmpty { return sessions }
        let known = Set(sessions.map(\.id))
        return (sessions + conductor.sessions.filter { !known.contains($0.id) }).sortedForDisplay()
    }

    /// The Conductor workspace a session is in, if any.
    func workspace(of session: AgentSession) -> ConductorWorkspace? {
        let id = conductor.owners[session.id]
        return conductor.workspaces.first { $0.id == id || (!$0.path.isEmpty && (session.cwd == $0.path || session.cwd.hasPrefix($0.path + "/"))) }
    }

    func open(_ workspace: ConductorWorkspace) {
        if let link = Conductor.link(workspace: workspace.id, session: workspace.activeSession) { NSWorkspace.shared.open(link) }
    }

    func newTask(in workspace: ConductorWorkspace) {
        if let link = Conductor.link(newTask: nil, repoPath: workspace.repoPath) { NSWorkspace.shared.open(link) }
    }

    /// Fresh from Conductor.
    func conductorWorkspaces() async -> [ConductorWorkspace] {
        let store = conductorStore
        let new = await withCheckedContinuation { done in samplerQueue.async { done.resume(returning: store.loadIfChanged()) } }
        if let new { conductor = new }
        return conductor.workspaces
    }

    /// Names the user is likely to say.
    private var spokenNames: [String] {
        let running = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.compactMap(\.localizedName)
        return Array((["Conductor", "Claude", "Slack"] + running + Set(conductor.workspaces.map(\.repo)).sorted()
            + conductor.workspaces.prefix(40).map(\.name)).prefix(100))
    }

    // MARK: A running session's chat

    struct Chat: Equatable {
        enum State: Equatable { case ready, sending, sent, failed(String) }
        var session: AgentSession
        var host: SessionHost?
        var state = State.ready
    }

    @Published private(set) var chat: Chat?
    @Published var reply = ""

    /// Brings a session's chat to the front, and offers to write to it from here.
    func openChat(_ session: AgentSession) {
        chat = Chat(session: session)
        page = .chat
        let owner = workspace(of: session), id = conductor.chats[session.id]
        Task {
            let host: SessionHost?
            if let owner { host = .conductor(workspace: owner, chat: id) } else { host = await Task.detached { SessionHost.find(session) }.value }
            guard chat?.session.id == session.id else { return }
            chat?.host = host
            await host?.show()
        }
    }

    func sendReply() {
        let text = reply.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !text.isEmpty, var current = chat, let host = current.host, current.state != .sending else { return }
        current.state = .sending
        chat = current
        Task {
            do {
                try await actions.reply(text, in: host)
                if chat?.session.id == current.session.id { chat?.state = .sent }
                reply = ""
            } catch {
                if chat?.session.id == current.session.id { chat?.state = .failed((error as? ToolError)?.message ?? error.localizedDescription) }
            }
        }
    }

    func closeChat() {
        chat = nil
        reply = ""
        if page == .chat { page = .home }
    }

    /// Something needs to stay on screen even when the pointer is elsewhere.
    var isPinned: Bool { assistant.isOpen || chat?.state == .sending || page == .chat && !reply.isEmpty || !ringing.isEmpty || calls.isPinned }

    /// The notch plus room for status on both sides when there is any.
    var collapsedSize: CGSize {
        CGSize(width: notchSize.width + wingWidth * 2, height: notchSize.height)
    }

    func start() {
        isConnected = installer.isInstalled
        keepConnected()
        try? store.prepare()
        let descriptor = Darwin.open(store.directory.path, O_EVTONLY)
        if descriptor >= 0 {
            let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: .write, queue: .main)
            source.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.reloadSessions() } }
            source.setCancelHandler { close(descriptor) }
            source.resume()
            watcher = source
        }
        assistant.directory = store.directory.deletingLastPathComponent()
        assistant.socket = { [weak self] in
            guard let self else { throw CocoaError(.fileNoSuchFile) }
            return try serveTools()
        }
        assistant.memory = { [weak self] in self?.memory.summary() ?? "" }
        assistant.glance = { [weak self] in await self?.actions.glance() ?? "" }
        assistant.stopActions = { [weak self] in self?.actions.stop() }
        assistant.perform = { [weak self] in
            guard let self else { throw ToolError("Notch is closing.") }
            return try await actions.perform($0.tool, $0.input).text
        }
        assistant.words = { [weak self] in self?.spokenNames ?? [] }
        calls.words = assistant.words
        calls.directory = assistant.directory.appendingPathComponent("calls", isDirectory: true)
        calls.start()
        restoreTimers()
        sampleUsage()
        refreshConductor()
        schedule()
    }

    private func serveTools() throws -> String {
        if let toolSocket { return toolSocket.path }
        let path = assistant.directory.appendingPathComponent("assistant.sock").path
        let server = ToolServer { [weak self] tool, input in
            guard let self else { throw ToolError("Notch is closing.") }
            return try await self.actions.perform(tool, input)
        }
        let socket = try SocketServer(path: path, server: server)
        toolSocket = socket
        return socket.path
    }

    // MARK: Timers

    func addTimer(_ countdown: Countdown) {
        timers = (timers + [countdown]).sorted { $0.end < $1.end }
        saveTimers()
    }

    func cancelTimers(label: String?) -> Int {
        let before = timers.count
        timers.removeAll { label == nil || $0.label.localizedCaseInsensitiveCompare(label!) == .orderedSame }
        saveTimers()
        return before - timers.count
    }

    func cancel(_ countdown: Countdown) {
        timers.removeAll { $0.id == countdown.id }
        saveTimers()
    }

    func dismissRinging() { ringing = [] }

    private func restoreTimers() {
        guard let data = UserDefaults.standard.data(forKey: "timers"),
              let saved = try? JSONDecoder().decode([Countdown].self, from: data) else { return }
        // One that ran out while the app was closed is old news.
        timers = saved.filter { $0.end > Date() }
        saveTimers()
    }

    private func saveTimers() {
        UserDefaults.standard.set(try? JSONEncoder().encode(timers), forKey: "timers")
        ring?.invalidate()
        ring = nil
        guard let next = timers.first else { return }
        let timer = Timer(fire: next.end, interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.timerEnded() }
        }
        RunLoop.main.add(timer, forMode: .common)
        ring = timer
    }

    private func timerEnded() {
        let now = Date()
        let ended = timers.filter { $0.end <= now }
        timers.removeAll { $0.end <= now }
        saveTimers()
        guard !ended.isEmpty else { return }
        ringing += ended
        chime(ringing.map(\.id), times: 20)
    }

    /// Repeats until dismissed, or for about a minute.
    private func chime(_ ids: [UUID], times: Int) {
        guard times > 0, !ringing.isEmpty, ringing.map(\.id) == ids else {
            if times == 0, ringing.map(\.id) == ids { ringing = [] }
            return
        }
        NSSound(named: "Glass")?.play()
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in self?.chime(ids, times: times - 1) }
    }

    // MARK: Assistant

    func statusReport() -> String {
        var lines: [String] = []
        if let memory = usage.memory { lines.append("Memory: \(Format.memory(memory.used)) of \(Format.memory(memory.total))") }
        if let cpu = usage.cpu { lines.append("CPU: \(Format.percent(cpu))") }
        if let disk = usage.disk { lines.append("Disk: \(Format.disk(disk.used)) used of \(Format.disk(disk.total))") }
        if let download = usage.download { lines.append("Network: \(Format.rate(download)) down, \(Format.rate(usage.upload ?? 0)) up") }
        if let battery = usage.battery {
            lines.append("Battery: \(Format.percent(battery.fraction)), \(battery.isPluggedIn ? "plugged in" : "on battery")")
        }
        let now = Date()
        lines += timers.map { "Timer \($0.label): \($0.remaining(at: now)) left" }
        lines += allSessions.map { "Claude Code in \($0.name): \($0.state.rawValue), \($0.detail), for \(Format.elapsed(now.timeIntervalSince($0.since)))" }
        if allSessions.isEmpty { lines.append("No Claude Code sessions running") }
        return lines.joined(separator: "\n")
    }

    func setExpanded(_ expanded: Bool) {
        guard expanded != isExpanded else { return }
        isExpanded = expanded
        if !expanded { page = .home; chat = nil }
        if expanded {
            isConnected = installer.isInstalled
            keepConnected()
            refreshConductor()
            // Rates need a recent reading to compare with, so take one now and show the next.
            samplerQueue.async { [sampler] in _ = sampler.sample() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                if self?.isExpanded == true { self?.sampleUsage() }
            }
        }
        schedule()
    }

    func setConnectsClaude(_ connects: Bool) {
        connectsClaude = connects
        UserDefaults.standard.set(connects, forKey: "connectsClaude")
        change { connects ? try installer.install() : try installer.uninstall() }
    }

    /// Connects without asking again, for example after the settings file was replaced.
    private func keepConnected() {
        // Only the installed copy: a test build would leave hooks pointing at a file that's about to go.
        guard connectsClaude, !isConnected, Bundle.main.bundlePath.contains("/Applications/"),
              FileManager.default.fileExists(atPath: NSHomeDirectory() + "/.claude") else { return }
        change { try installer.install() }
    }

    private func change(_ edit: () throws -> Void) {
        do {
            try edit()
            connectError = nil
        } catch {
            connectError = error.localizedDescription
        }
        isConnected = installer.isInstalled
    }

    /// Every second while the panel is open; rarely otherwise, and then only to notice agents that have quit.
    private func schedule() {
        timer?.invalidate()
        let timer = Timer(timeInterval: isExpanded ? 1 : 10, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        timer.tolerance = isExpanded ? 0.1 : 4
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        reloadSessions()
    }

    private func refresh() {
        // New sessions are announced by the folder watcher.
        if !sessions.isEmpty { reloadSessions() }
        if isExpanded { sampleUsage() }
        // Costs one file check unless Conductor wrote something.
        if isExpanded || !NSRunningApplication.runningApplications(withBundleIdentifier: ConductorStore.bundle).isEmpty { refreshConductor() }
    }

    private func refreshConductor() {
        samplerQueue.async { [conductorStore] in
            guard let new = conductorStore.loadIfChanged() else { return }
            DispatchQueue.main.async { self.conductor = new }
        }
    }

    private func sampleUsage() {
        samplerQueue.async { [sampler] in
            let usage = sampler.sample()
            DispatchQueue.main.async { self.usage = usage }
        }
    }

    private func reloadSessions() {
        let new = store.load(isAlive: AgentProcess.isAlive)
        if new != sessions { sessions = new }
    }
}
