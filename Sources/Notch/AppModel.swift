import AppKit
import NotchCore

@MainActor
final class AppModel: ObservableObject {
    @Published private(set) var sessions: [AgentSession] = []
    @Published private(set) var usage = SystemUsage()
    @Published private(set) var isConnected = false
    @Published private(set) var connectError: String?
    @Published private(set) var isExpanded = false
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

    /// Sessions worth showing beside the notch.
    var activeSessions: [AgentSession] { sessions.filter { $0.state != .idle } }

    /// The notch plus room for status on both sides when there is any.
    var collapsedSize: CGSize {
        CGSize(width: notchSize.width + (activeSessions.isEmpty ? 0 : NotchView.wingWidth * 2), height: notchSize.height)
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
        schedule()
    }

    func setExpanded(_ expanded: Bool) {
        guard expanded != isExpanded else { return }
        isExpanded = expanded
        if expanded { isConnected = installer.isInstalled }
        schedule()
    }

    func connect() {
        do {
            try installer.install()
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
