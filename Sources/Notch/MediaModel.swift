import AppKit
import NotchCore

/// What's playing in any app, and its controls. A small helper sleeps until a player says something changed, and passes it on.
@MainActor @Observable
final class MediaModel {
    enum Command: Int { case play = 0, pause = 1, toggle = 2, next = 4, previous = 5 }

    /// One line in the panel.
    struct Row: Identifiable {
        var id: String
        var title: String
        var detail: String
        var app: String?
        var art: NSImage?
        var isPlaying: Bool
        /// Nil for something that can only be shown.
        var player: MediaPlayer?
        var tab: BrowserTabs.Tab?
    }

    private(set) var players: [MediaPlayer] = []
    private var pictures: [Int: (song: String, image: NSImage)] = [:]
    /// Other tabs with sound, looked up while the panel is open.
    private var tabs: [BrowserTabs.Tab] = []
    /// When each was paused, if that was while the app watched.
    @ObservationIgnored private var pausedAt: [Int: Date] = [:]
    @ObservationIgnored private var helper: MediaHelper?
    @ObservationIgnored private var failures = 0
    @ObservationIgnored private var isLooking = false
    @ObservationIgnored var onChange: () -> Void = {}
    /// Paused only while the user talks.
    @ObservationIgnored private var held = Set<Int>()
    var isHeld: Bool { !held.isEmpty }

    /// The one that counts where there's room for one: what's playing, before what was.
    private var main: MediaPlayer? {
        players.first { $0.track.isPlaying && $0.isCurrent } ?? players.first { $0.track.isPlaying } ?? players.first { $0.isControllable && isRecent($0) }
    }
    var track: MediaTrack? { main?.track }
    var art: NSImage? { main.flatMap(picture) }
    var isPlaying: Bool { main?.track.isPlaying == true }

    /// Something paused a while ago is no longer of interest.
    private func isRecent(_ player: MediaPlayer) -> Bool {
        pausedAt[player.id].map { Date().timeIntervalSince($0) < 600 } == true
    }

    private func picture(_ player: MediaPlayer) -> NSImage? { pictures[player.id].flatMap { $0.song == player.song ? $0.image : nil } }

    /// Everything that's playing, and what was a moment ago.
    var rows: [Row] {
        let shown = players.filter { $0.track.isPlaying || isRecent($0) }
        let first = main?.id
        var rows = shown.sorted { ($0.id == first ? 0 : 1, $0.id) < ($1.id == first ? 0 : 1, $1.id) }.map { player in
            let known = tabs.first { $0.pid == pid_t(player.id) && $0.sound.isSame(as: player.track) }
            return Row(id: "\(player.id)", title: player.track.name, detail: Self.detail(player.track.performer, known?.sound.site, player.track.app), app: player.track.app,
                       art: picture(player), isPlaying: player.track.isPlaying, player: player.isControllable ? player : nil, tab: known)
        }
        for tab in tabs where !shown.contains(where: { pid_t($0.id) == tab.pid && tab.sound.isSame(as: $0.track) }) {
            rows.append(Row(id: "\(tab.pid)/\(tab.sound.title)", title: tab.sound.title, detail: Self.detail(nil, tab.sound.site, tab.app), app: tab.app, art: nil, isPlaying: true, player: nil, tab: tab))
        }
        return Array(rows.prefix(4))
    }

    /// "Daft Punk · YouTube", or the app where the site isn't known.
    private static func detail(_ performer: String?, _ site: String?, _ app: String?) -> String {
        let place = site ?? app.flatMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0)?.deletingPathExtension().lastPathComponent }
        return [performer, place].compactMap { $0?.isEmpty == false ? $0 : nil }.joined(separator: " · ")
    }

    func start() {
        let library = Bundle.main.privateFrameworksURL?.appendingPathComponent("NotchMedia.dylib").path ?? ""
        guard FileManager.default.fileExists(atPath: library) else { return }
        helper = try? MediaHelper(library: library, onLine: { [weak self] line in
            MainActor.assumeIsolated { self?.read(line) }
        }, onExit: { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.helper = nil
                self.show([])
                self.failures += 1
                // Not again and again on a macOS where it can't work.
                guard self.failures < 5 else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in self?.start() }
            }
        })
    }

    private func read(_ line: Data) {
        switch MediaNews(line: line) {
        case .players(let new): show(new)
        case .art(let player, let song, let data): if let image = NSImage(data: data) { pictures[player] = (song, image); onChange() }
        case nil: break
        }
    }

    private func show(_ new: [MediaPlayer]) {
        let playing = Set(players.filter(\.track.isPlaying).map(\.id))
        for player in new { if player.track.isPlaying { pausedAt[player.id] = nil } else if playing.contains(player.id) { pausedAt[player.id] = Date() } }
        let ids = Set(new.map(\.id))
        pictures = pictures.filter { ids.contains($0.key) }
        pausedAt = pausedAt.filter { ids.contains($0.key) }
        if new != players { players = new }
        onChange()
    }

    /// While the panel is open. Costs one look at the browser's row of tabs.
    func lookAtTabs() {
        let browsers = players.filter { !$0.isScriptable }.map { (pid_t($0.id), $0.track.app) }
        guard !browsers.isEmpty else { if !tabs.isEmpty { tabs = [] }; return }
        guard !isLooking else { return }
        isLooking = true
        Task {
            let new = await Task.detached { browsers.flatMap { BrowserTabs.playing(in: $0.0, app: $0.1) } }.value
            isLooking = false
            if new != tabs { tabs = new }
        }
    }

    /// Whether there was something to send it to. Without a player it's for whatever plays, and a pause is for everything that does.
    @discardableResult func send(_ command: Command, to player: MediaPlayer? = nil) -> Bool {
        if player == nil, command == .pause {
            let all = players.filter { $0.track.isPlaying && $0.isControllable }
            all.forEach { send(.pause, to: $0) }
            return !all.isEmpty
        }
        guard let player = player ?? main, player.isControllable else { return false }
        if player.isCurrent, let helper { helper.send(String(command.rawValue)) } else if player.isScriptable, let app = player.track.app { Self.script(command, app) } else { return false }
        // Shown at once. The player corrects it if it didn't go along.
        if [.play, .pause, .toggle].contains(command) {
            var new = players
            guard let index = new.firstIndex(where: { $0.id == player.id }) else { return true }
            new[index].track.isPlaying = command == .toggle ? !player.track.isPlaying : command == .play
            show(new)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak helper] in helper?.send("look") }
        }
        return true
    }

    /// Spotify and Music listen to scripts, whatever else is playing.
    private static func script(_ command: Command, _ app: String) {
        let word: String
        switch command {
        case .play: word = "play"
        case .pause: word = "pause"
        case .toggle: word = "playpause"
        case .next: word = "next track"
        case .previous: word = "previous track"
        }
        Task { _ = await SystemPrompt.allowing { await Notch.Command.run("/usr/bin/osascript", ["-e", "tell application id \"\(app)\" to \(word)"], timeout: 60) } }
    }

    func hold() {
        let playing = players.filter { $0.track.isPlaying && $0.isControllable }
        held.formUnion(playing.map(\.id))
        playing.forEach { send(.pause, to: $0) }
    }

    func release() {
        let old = held
        held = []
        for player in players where old.contains(player.id) && !player.track.isPlaying { send(.play, to: player) }
    }

    /// The user decided about it themselves.
    func letGo() { held = [] }

    /// Where it's playing, down to the tab.
    func open(_ row: Row) {
        if let tab = row.tab { BrowserTabs.show(tab); return }
        guard let app = row.app, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: .init())
    }
}

/// The tabs of a browser that make sound, read from its window. The pages themselves aren't touched.
enum BrowserTabs {
    struct Tab: Equatable, @unchecked Sendable {
        var pid: pid_t
        var app: String?
        var sound: SoundTab
        var element: AXUIElement
        var window: AXUIElement

        static func == (one: Tab, other: Tab) -> Bool { one.pid == other.pid && one.sound == other.sound && CFEqual(one.element, other.element) }
    }

    static func playing(in pid: pid_t, app: String?) -> [Tab] {
        guard AXIsProcessTrusted() else { return [] }
        let browser = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(browser, 0.3)
        var found: [Tab] = []
        for window in children(browser, kAXWindowsAttribute) {
            var left = 400
            walk(window, depth: 0, left: &left) { element, label in
                if let sound = SoundTab(label: label) { found.append(Tab(pid: pid, app: app, sound: sound, element: element, window: window)) }
            }
        }
        return found
    }

    static func show(_ tab: Tab) {
        AXUIElementPerformAction(tab.element, kAXPressAction as CFString)
        AXUIElementPerformAction(tab.window, kAXRaiseAction as CFString)
        NSRunningApplication(processIdentifier: tab.pid)?.activate()
    }

    private static func walk(_ element: AXUIElement, depth: Int, left: inout Int, _ found: (AXUIElement, String) -> Void) {
        left -= 1
        guard depth < 14, left > 0 else { return }
        let role = text(element, kAXRoleAttribute)
        if role == "AXWebArea" { return }
        if role == "AXRadioButton" || role == "AXTab" { if let label = text(element, kAXTitleAttribute) ?? text(element, kAXDescriptionAttribute) { found(element, label) }; return }
        for child in children(element, kAXChildrenAttribute) { walk(child, depth: depth + 1, left: &left, found) }
    }

    private static func children(_ element: AXUIElement, _ name: String) -> [AXUIElement] {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value as? [AXUIElement] ?? [] : []
    }

    private static func text(_ element: AXUIElement, _ name: String) -> String? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value as? String : nil
    }
}

/// macOS answers only its own programs, so its perl runs the helper. It quits by itself when Notch does.
private final class MediaHelper {
    private let process = Process(), input = Pipe(), output = Pipe()

    /// `onLine` and `onExit` are called on the main queue.
    init(library: String, onLine: @escaping (Data) -> Void, onExit: @escaping () -> Void) throws {
        let script = "my $l = DynaLoader::dl_load_file($ARGV[0], 0) or die; "
            + "DynaLoader::dl_install_xsub('main::media', DynaLoader::dl_find_symbol($l, 'notch_media')); media()"
        process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        process.arguments = ["-MDynaLoader", "-e", script, library]
        process.environment = ["LC_ALL": "C"]
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.qualityOfService = .userInitiated
        var lines = LineBuffer()
        output.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            guard !data.isEmpty else {
                handle.readabilityHandler = nil
                DispatchQueue.main.async(execute: onExit)
                return
            }
            let new = lines.add(data)
            if !new.isEmpty { DispatchQueue.main.async { new.forEach(onLine) } }
        }
        try process.run()
    }

    func send(_ line: String) {
        guard process.isRunning else { return }
        try? input.fileHandleForWriting.write(contentsOf: Data((line + "\n").utf8))
    }
}
