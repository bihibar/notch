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
        var date: Date? { CallsModel.fileDate.date(from: String(name.prefix(16))) }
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

    /// Notes are written by Apple's small model instead of Claude, so nothing said leaves this Mac.
    @Published var staysHere = UserDefaults.standard.bool(forKey: "keepsCallsHere") {
        didSet { UserDefaults.standard.set(staysHere, forKey: "keepsCallsHere") }
    }
    /// Downloading what tells voices apart and hears names better.
    @Published private(set) var isPreparing = false
    @Published private(set) var isPrepared = CallHelper.isReady

    /// Names and terms to listen for.
    var words: () -> [String] = { [] }
    var projects: () -> [String] = { [] }
    var directory = FileManager.default.temporaryDirectory
    /// The transcript stays open beside whatever else is on screen, until the call is over.
    @Published var isKept = false
    var isPinned: Bool { isAsking || ready != nil || isKept }
    var isTranscribing: Bool { if case .transcribing = phase { return true } else { return false } }
    var isWriting: Bool { if case .writing = phase { return true } else { return false } }
    /// A `LiveCall`, while there is one.
    @Published private(set) var live: AnyObject?
    var isShown = false {
        didSet { if #available(macOS 26.0, *), isShown != oldValue { (live as? LiveCall)?.isShown = isShown } }
    }

    private var watcher: AudioWatcher?
    private var bundle = ""
    private var meeting: String?
    private var recorder: AnyObject?
    private var speakers: SpeakerWatch?
    private var expiry: Task<Void, Never>?

    func start() {
        guard #available(macOS 26.0, *) else { return }
        reload()
        // Left behind if Notch quit during a call.
        try? FileManager.default.removeItem(at: CallRecorder.folder(in: directory))
        let watcher = AudioWatcher { [weak self] in self?.changed($0) }
        self.watcher = watcher
        watcher.start()
        Task { _ = await SpeechStream.readyLocale() }
    }

    private func changed(_ change: CallDetector.Change) {
        switch change {
        case .started(let app):
            // The previous call's notes may still be being written; that carries on by itself.
            bundle = app
            problem = nil
            meeting = AudioWatcher.meeting(in: app)
            phase = .detected(app: meeting ?? Audio.name(ofApp: app))
            isKept = false
            // Shown either way: to ask, or to say that it's being transcribed.
            isAsking = true
            hide(after: isAutomatic ? 8 : 20)
            if isAutomatic { transcribe() }
        case .ended:
            isAsking = false
            if case .transcribing = phase { stop() } else { phase = .none }
        }
    }

    func decline() { isAsking = false }

    /// The last call taken off the front page, by name. Names begin with the date, so older ones are off it too.
    @Published private var dismissed = UserDefaults.standard.string(forKey: "dismissedCall") ?? ""

    /// The latest call stays at hand for the rest of the day, unless it's been put away.
    var latest: Note? {
        guard !isWriting, let note = ready ?? notes.first, note.name > dismissed else { return nil }
        return ready != nil || note.date.map(Calendar.current.isDateInToday) == true ? note : nil
    }

    func dismiss(_ note: Note) {
        dismissed = max(dismissed, note.name)
        UserDefaults.standard.set(dismissed, forKey: "dismissedCall")
        ready = nil
    }

    /// To the Trash, from where it can be put back.
    func remove(_ note: Note) {
        dismiss(note)
        do { try FileManager.default.trashItem(at: note.url, resultingItemURL: nil) } catch { problem = "That call couldn't be moved to the Trash." }
        reload()
    }

    func document(_ note: Note) -> CallDocument? { (try? String(contentsOf: note.url, encoding: .utf8)).map(CallDocument.init) }

    func transcribe() {
        guard #available(macOS 26.0, *), case .detected(let app) = phase else { return }
        if !isAutomatic { isAsking = false }
        problem = nil
        let bundle = bundle
        Task {
            guard await SystemPrompt.allowing({ await Listener.requestAccess() }) else { problem = Listener.Failure.notAllowed.errorDescription; return }
            guard let locale = await SpeechStream.readyLocale() else { problem = "Speech recognition isn't available for your language."; return }
            guard phase == .detected(app: app) else { return }
            let speakers = SpeakerWatch(bundle: bundle), live = LiveCall(locale: locale, words: words(), speakers: speakers)
            let recorder = try? CallRecorder(app: bundle, directory: directory, onMine: live.myStream.add, onTheirs: live.theirStream.add)
            do {
                guard let recorder else { throw Listener.Failure.unavailable }
                try recorder.start()
                self.recorder = recorder
                self.speakers = speakers
                live.isShown = isShown
                self.live = live
                phase = .transcribing(app: app, since: Date())
            } catch {
                await recorder?.finish()
                recorder?.discard()
                _ = await speakers?.finish()
                live.myStream.cancel()
                live.theirStream.cancel()
                problem = "Notch couldn't listen to this call. Allow it in System Settings > Privacy & Security > Screen & System Audio Recording."
            }
        }
    }

    /// Ends listening and writes the notes, whether or not the call goes on.
    func stop() {
        guard #available(macOS 26.0, *), case .transcribing(let app, let start) = phase, let recorder = recorder as? CallRecorder else { return }
        let speakers = speakers, live = live as? LiveCall
        self.recorder = nil
        self.speakers = nil
        phase = .writing(app: app)
        let isMeeting = meeting != nil
        Task {
            await recorder.finish()
            let length = Date().timeIntervalSince(start), names = await speakers?.finish() ?? SpeakerNames()
            let heard = await live?.finish()
            await write(CallTranscript(app: app, start: start), heard: heard, from: recorder, length: length, names: names, isMeeting: isMeeting)
            recorder.discard()
            if phase == .writing(app: app) { phase = .none; isKept = false; self.live = nil }
        }
    }

    @available(macOS 26.0, *)
    private func write(_ call: CallTranscript, heard: CallHearing?, from recorder: CallRecorder, length: Double, names: SpeakerNames, isMeeting: Bool) async {
        guard let locale = await SpeechStream.readyLocale() else { return }
        // Something to read right away. What takes longer replaces it.
        var quick = heard.map { [$0.mine, $0.theirs] } ?? []
        if quick.isEmpty { quick = await CallReader.quickWords(mine: recorder.mine, theirs: recorder.theirs, locale: locale) }
        var transcript = call
        CallHearing(mine: quick[0], theirs: quick[1], turns: names.glimpses)
            .lines(start: call.start, names: Dictionary(uniqueKeysWithValues: names.people.map { ($0, $0) })).forEach { transcript.add($0) }
        // Without anyone else, and outside a meeting, it was a voice note or a microphone test.
        guard transcript.isCall || isMeeting && !transcript.lines.isEmpty else {
            problem = "Nobody was heard on that call, so there are no notes."
            isAsking = true
            hide(after: 8)
            return
        }
        guard var note = write(transcript, notes: nil) else { problem = "The transcript couldn't be saved."; return }
        func save(notes: String?) {
            guard let better = write(transcript, notes: notes) else { return }
            if better != note { try? FileManager.default.removeItem(at: note.url) }
            note = better
            reload()
        }
        reload()
        let folders = projects(), packages = await Task.detached(priority: .utility) { ProjectWords.packages(in: folders) }.value
        let terms = names.people + words() + packages
        let better = await CallReader.lines(mine: recorder.mine, theirs: recorder.theirs, quick: quick, start: call.start, length: length, names: names, terms: terms, locale: locale)
        if !better.isEmpty {
            transcript = call
            better.forEach { transcript.add($0) }
        }
        let lines = transcript.cleaned
        transcript = transcript.with(await CallReader.corrected(lines, terms: terms, ordinary: CallReader.ordinary(lines, language: locale.identifier), staysHere: staysHere, directory: directory))
        save(notes: nil)
        if transcript.plainText.count > 200, let notes = await CallReader.notes(transcript.lines, staysHere: staysHere, directory: directory) { save(notes: notes) }
        reload()
        ready = note
        hide(after: 15)
    }

    /// Downloads the speech and voice models, once.
    func prepare() {
        guard !isPreparing else { return }
        isPreparing = true
        Task {
            isPrepared = await CallHelper.prepare()
            isPreparing = false
            problem = isPrepared ? nil : "The download didn't finish. Try again when you're online."
        }
    }

    /// How file names begin.
    nonisolated private static let fileDate = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm"
        return formatter
    }()

    private func write(_ transcript: CallTranscript, notes: String?) -> Note? {
        let document = transcript.document(notes: notes, date: transcript.start.formatted(date: .long, time: .shortened))
        let url = directory.appendingPathComponent(CallTranscript.fileName(title: document.title, date: Self.fileDate.string(from: transcript.start)))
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
