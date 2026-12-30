import AppKit
import NotchCore

@MainActor
final class AppModel: ObservableObject {
    @Published private(set) var sessions: [AgentSession] = []
    @Published private(set) var usage = SystemUsage()
    @Published private(set) var isConnected = false
    @Published private(set) var connectError: String?
    @Published private(set) var isExpanded = false
    @Published private(set) var timers: [Countdown] = []
    /// Timers that went off and haven't been dismissed.
    @Published private(set) var ringing: [Countdown] = []
    let assistant = AssistantModel()
    /// Size of the physical notch (or of the stand-in on displays without one).
    @Published var notchSize = CGSize(width: 180, height: 32)
    /// Measured by the view, used to know when the pointer has left.
    var panelSize = CGSize.zero

    private let store = SessionStore()
    private let installer = HookInstaller(executable: Bundle.main.executablePath ?? CommandLine.arguments[0])
    private let sampler = UsageSampler()
    private let samplerQueue = DispatchQueue(label: "usage", qos: .utility)
    private var watcher: DispatchSourceFileSystemObject?
    private var timer: Timer?
    private var ring: Timer?
    private var toolSocket: SocketServer?
    private lazy var actions = MacActions(model: self)

    /// What sits beside the notch. An agent that needs the user comes first, then a running timer.
    enum BarItem: Equatable {
        case agents(AgentSession, count: Int)
        case timer(Countdown)
    }

    var barItem: BarItem? {
        let active = activeSessions
        if let first = active.first, first.state == .needsYou || timers.isEmpty { return .agents(first, count: active.count) }
        return timers.first.map(BarItem.timer)
    }

    var wingWidth: CGFloat {
        switch barItem {
        case nil: return 0
        case .agents: return 36
        case .timer(let timer): return timer.end.timeIntervalSinceNow >= 3600 ? 72 : 56
        }
    }

    /// Sessions worth showing beside the notch.
    var activeSessions: [AgentSession] { sessions.filter { $0.state != .idle } }

    /// Something needs to stay on screen even when the pointer is elsewhere.
    var isPinned: Bool { assistant.isOpen || !ringing.isEmpty }

    /// The notch plus room for status on both sides when there is any.
    var collapsedSize: CGSize {
        CGSize(width: notchSize.width + wingWidth * 2, height: notchSize.height)
    }

    func start() {
        isConnected = installer.isInstalled
        try? store.prepare()
        let descriptor = open(store.directory.path, O_EVTONLY)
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
        restoreTimers()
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
        lines += sessions.map { "Claude Code in \($0.name): \($0.state.rawValue), \($0.detail), for \(Format.elapsed(now.timeIntervalSince($0.since)))" }
        if sessions.isEmpty { lines.append("No Claude Code sessions running") }
        return lines.joined(separator: "\n")
    }

    func setExpanded(_ expanded: Bool) {
        guard expanded != isExpanded else { return }
        isExpanded = expanded
        if expanded { isConnected = installer.isInstalled }
        schedule()
    }

    func connect() { change { try installer.install() } }
    func disconnect() { change { try installer.uninstall() } }

    private func change(_ edit: () throws -> Void) {
        do {
            try edit()
            connectError = nil
        } catch {
            connectError = error.localizedDescription
        }
        isConnected = installer.isInstalled
    }

    /// Every second while the panel is open; rarely otherwise, to stay out of the way.
    private func schedule() {
        timer?.invalidate()
        let timer = Timer(timeInterval: isExpanded ? 1 : 5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        timer.tolerance = isExpanded ? 0.1 : 1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        refresh()
    }

    private func refresh() {
        reloadSessions()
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
