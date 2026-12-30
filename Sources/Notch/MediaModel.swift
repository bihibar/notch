import AppKit
import NotchCore

/// What's playing in any app, and its controls. A small helper sleeps until a player says something changed, and passes it on.
@MainActor @Observable
final class MediaModel {
    enum Command: Int { case play = 0, pause = 1, toggle = 2, next = 4, previous = 5 }

    private(set) var track: MediaTrack?
    private(set) var art: NSImage?
    @ObservationIgnored private var artKey = ""
    @ObservationIgnored private var pausedAt = Date()
    @ObservationIgnored private var helper: MediaHelper?
    @ObservationIgnored private var failures = 0
    @ObservationIgnored var onChange: () -> Void = {}
    /// Paused only while the user talks.
    @ObservationIgnored private(set) var isHeld = false

    var isPlaying: Bool { track?.isPlaying == true }
    /// Something paused a while ago is no longer of interest.
    var isShown: Bool { isPlaying || track != nil && Date().timeIntervalSince(pausedAt) < 600 }

    func start() {
        let library = Bundle.main.privateFrameworksURL?.appendingPathComponent("NotchMedia.dylib").path ?? ""
        guard FileManager.default.fileExists(atPath: library) else { return }
        helper = try? MediaHelper(library: library, onLine: { [weak self] line in
            MainActor.assumeIsolated { self?.show(MediaTrack(line: line)) }
        }, onExit: { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.helper = nil
                self.show(nil)
                self.failures += 1
                // Not again and again on a macOS where it can't work.
                guard self.failures < 5 else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in self?.start() }
            }
        })
    }

    /// Whether there was something to send it to.
    @discardableResult func send(_ command: Command) -> Bool {
        guard let helper, var new = track else { return false }
        helper.send(String(command.rawValue))
        // Shown at once. The player corrects it if it didn't go along.
        if [.play, .pause, .toggle].contains(command) {
            new.isPlaying = command == .toggle ? !new.isPlaying : command == .play
            show(new)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak helper] in helper?.send("look") }
        }
        return true
    }

    func hold() {
        guard isPlaying else { return }
        isHeld = true
        send(.pause)
    }

    func release() {
        guard isHeld else { return }
        isHeld = false
        if !isPlaying { send(.play) }
    }

    /// The user decided about it themselves.
    func letGo() { isHeld = false }

    func openApp() {
        guard let app = track?.app, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: .init())
    }

    private func show(_ new: MediaTrack?) {
        if isPlaying, new?.isPlaying != true { pausedAt = Date() }
        if let data = new?.art, let image = NSImage(data: data) {
            art = image
            artKey = new!.key
        } else if let new, new.key != artKey, art != nil { art = nil; artKey = "" }
        var new = new
        new?.art = nil
        if new != track { track = new }
        onChange()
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
