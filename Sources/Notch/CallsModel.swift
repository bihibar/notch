import AppKit
import NotchCore

/// The call going on now, and notes from past ones.
@MainActor
final class CallsModel: ObservableObject {
    enum Phase: Equatable {
        case none
        /// On a call, not listening.
        case detected(app: String)
        case transcribing(app: String, since: Date)
        case writing(app: String)
    }

    struct Note: Equatable, Identifiable {
        var url: URL
        var id: String { url.lastPathComponent }
        var name: String { url.deletingPathExtension().lastPathComponent }
        /// The name without the date it starts with.
        var title: String { String(name.dropFirst(17)) }
    }

    @Published private(set) var phase = Phase.none
    /// Asking whether to transcribe, or showing that notes are ready. Keeps the panel open for a while.
    @Published private(set) var isAsking = false
    @Published private(set) var ready: Note?
    @Published private(set) var problem: String?
    @Published private(set) var notes: [Note] = []
    @Published var isAutomatic = UserDefaults.standard.bool(forKey: "transcribesCalls") {
        didSet { UserDefaults.standard.set(isAutomatic, forKey: "transcribesCalls") }
    }

    var words: () -> [String] = { [] }
    var directory = FileManager.default.temporaryDirectory
    var isPinned: Bool { isAsking || ready != nil }

    private var watcher: AudioWatcher?
    private var bundle = ""
    private var transcript: CallTranscript?
    private var recorder: AnyObject?
    private var expiry: Task<Void, Never>?

    func start() {
        guard #available(macOS 26.0, *) else { return }
        reload()
        let watcher = AudioWatcher { [weak self] in self?.changed($0) }
        self.watcher = watcher
        watcher.start()
    }

    private func changed(_ change: CallDetector.Change) {
        switch change {
        case .started(let app):
            // The previous call's notes may still be being written; that carries on by itself.
            bundle = app
            problem = nil
            phase = .detected(app: Audio.name(ofApp: app))
            if isAutomatic { transcribe() } else {
                isAsking = true
                hide(after: 20)
            }
        case .ended:
            isAsking = false
            if case .transcribing = phase { stop() } else { phase = .none }
        }
    }

    func decline() { isAsking = false }
    func dismissReady() { ready = nil }

    func transcribe() {
        guard #available(macOS 26.0, *), case .detected(let app) = phase else { return }
        isAsking = false
        problem = nil
        let bundle = bundle
        let add: (CallTranscript.Line) -> Void = { [weak self] in self?.transcript?.add($0) }
        Task {
            guard await SystemPrompt.allowing({ await Listener.requestAccess() }) else { problem = Listener.Failure.notAllowed.errorDescription; return }
            guard let locale = await SpeechStream.readyLocale() else { problem = "Speech recognition isn't available for your language."; return }
            guard phase == .detected(app: app) else { return }
            let recorder = CallRecorder(app: bundle, locale: locale, words: words(), onLine: add)
            do {
                try recorder.start()
                self.recorder = recorder
                transcript = CallTranscript(app: app, start: Date())
                phase = .transcribing(app: app, since: Date())
            } catch {
                await recorder.finish()
                problem = "Notch couldn't listen to this call. Allow it in System Settings > Privacy & Security > Screen & System Audio Recording."
            }
        }
    }

    /// Ends listening and writes the notes, whether or not the call goes on.
    func stop() {
        guard #available(macOS 26.0, *), case .transcribing(let app, _) = phase, let recorder = recorder as? CallRecorder else { return }
        self.recorder = nil
        phase = .writing(app: app)
        Task {
            await recorder.finish()
            let transcript = transcript
            self.transcript = nil
            if let transcript, transcript.isCall { await save(transcript) }
            if phase == .writing(app: app) { phase = .none }
        }
    }

    private func save(_ transcript: CallTranscript) async {
        let body = transcript.plainText
        // Saved before asking for notes, so nothing is lost if that fails.
        guard let first = write(transcript, notes: nil) else { problem = "The transcript couldn't be saved."; return }
        var note = first
        if body.count > 200, let notes = await ClaudeProcess.ask(CallTranscript.notesPrompt, about: body, directory: directory),
           let better = write(transcript, notes: notes) {
            if better != first { try? FileManager.default.removeItem(at: first.url) }
            note = better
        }
        reload()
        ready = note
        hide(after: 15)
    }

    private func write(_ transcript: CallTranscript, notes: String?) -> Note? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm"
        let document = transcript.document(notes: notes, date: transcript.start.formatted(date: .long, time: .shortened))
        let url = directory.appendingPathComponent(CallTranscript.fileName(title: document.title, date: formatter.string(from: transcript.start)))
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try Data(document.text.utf8).write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            return Note(url: url)
        } catch { return nil }
    }

    private func hide(after seconds: Double) {
        expiry?.cancel()
        expiry = Task {
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            isAsking = false
            ready = nil
        }
    }

    func reload() {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        notes = files.filter { $0.pathExtension == "md" }.map(Note.init).sorted { $0.name > $1.name }
    }

    func open(_ note: Note) {
        ready = nil
        NSWorkspace.shared.open(note.url)
    }

    func copy(_ note: Note) {
        guard let text = try? String(contentsOf: note.url, encoding: .utf8) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
