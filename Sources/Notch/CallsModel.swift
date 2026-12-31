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
    /// Offering to transcribe. Only seen by pointing at the notch: a call has the screen to itself.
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
    /// How far the notes are.
    enum Step: Int { case saving, voices, notes }
    @Published private(set) var step = Step.saving
    var isTranscribing: Bool { if case .transcribing = phase { return true } else { return false } }
    var isWriting: Bool { if case .writing = phase { return true } else { return false } }
    /// A `LiveCall`, while there is one.
    @Published private(set) var live: AnyObject?
    /// Changes many times a second, so only what draws it listens.
    let voice = CallVoice()
    var isShown = false {
        didSet { if #available(macOS 26.0, *), isShown != oldValue { (live as? LiveCall)?.isShown = isShown } }
    }

    /// Notes got a title, so their file has another name.
    var onMoved: (_ old: Note, _ new: Note) -> Void = { _, _ in }
    /// It should be transcribing, and can't.
    var hasFailed: Bool { if case .detected = phase { return problem != nil } else { return false } }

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
            isAsking = true
            if isAutomatic { transcribe() }
        case .ended:
            isAsking = false
            if case .transcribing = phase { stop() } else if !isWriting { phase = .none; problem = nil }
            // Stopped by hand before, its notes are on their way.
        }
    }

    func decline() { isAsking = false }

    /// The last call taken off the front page, by name. Names begin with the date, so older ones are off it too.
    @Published private var dismissed = UserDefaults.standard.string(forKey: "dismissedCall") ?? ""

    /// The latest call stays at hand for two hours, unless it's been put away. After that it's with the other calls.
    var latest: Note? {
        guard !isWriting, let note = ready ?? notes.first, note.name > dismissed else { return nil }
        return ready != nil || note.date.map { Date().timeIntervalSince($0) < 7200 } == true ? note : nil
    }

    var hasNews: Bool { phase != .none || problem != nil || latest != nil }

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
        isAsking = false
        problem = nil
        let bundle = bundle
        Task {
            guard await SystemPrompt.allowing({ await Listener.requestAccess() }) else { problem = Listener.Failure.notAllowed.errorDescription; return }
            guard let locale = await SpeechStream.readyLocale() else { problem = "Speech recognition isn't available for your language."; return }
            guard phase == .detected(app: app) else { return }
            let speakers = SpeakerWatch(bundle: bundle), live = LiveCall(locale: locale, words: words(), speakers: speakers)
            let recorder = try? CallRecorder(app: bundle, directory: directory, 
                                             onMine: { [voice, stream = live.myStream] in voice.add($0, isUser: true); stream.add($0) },
                                             onTheirs: { [voice, stream = live.theirStream] in voice.add($0, isUser: false); stream.add($0) })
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

    /// Notch is quitting in the middle of a call. What was heard so far is kept, without notes.
    func keep() {
        guard #available(macOS 26.0, *), case .transcribing(let app, let start) = phase, let live = live as? LiveCall else { return }
        var transcript = CallTranscript(app: app, start: start)
        live.soFar(start: start).forEach { transcript.add($0) }
        if transcript.isCall { _ = write(transcript, notes: nil) }
    }

    /// Ends listening and writes the notes, whether or not the call goes on.
    func stop() {
        guard #available(macOS 26.0, *), case .transcribing(let app, let start) = phase, let recorder = recorder as? CallRecorder else { return }
        let speakers = speakers, live = live as? LiveCall
        self.recorder = nil
        self.speakers = nil
        step = .saving
        phase = .writing(app: app)
        let isMeeting = meeting != nil
        Task {
            await recorder.finish()
            let length = Date().timeIntervalSince(start), names = await speakers?.finish() ?? SpeakerNames()
            let heard = await live?.finish()
            await write(CallTranscript(app: app, start: start), heard: heard, from: recorder, length: length, names: names, isMeeting: isMeeting)
            recorder.discard()
            if phase == .writing(app: app) { phase = .none; self.live = nil }
        }
    }

    @available(macOS 26.0, *)
    private func write(_ call: CallTranscript, heard: CallHearing?, from recorder: CallRecorder, length: Double, names: SpeakerNames, isMeeting: Bool) async {
        guard let locale = await SpeechStream.readyLocale() else { return }
        // Something to read right away. What takes longer replaces it.
        var quick = heard.map { [$0.mine, $0.theirs] } ?? []
        if quick.isEmpty { quick = await CallReader.quickWords(mine: recorder.mine, theirs: recorder.theirs, locale: locale) }
        let names = await Task.detached { [quick] in names.learned(theirs: quick[1], mine: quick[0]) }.value
        var transcript = call
        let first = quick
        await Task.detached {
            CallHearing(mine: first[0], theirs: first[1], turns: names.glimpses).lines(start: call.start, names: Dictionary(uniqueKeysWithValues: names.people.map { ($0, $0) }))
        }.value.forEach { transcript.add($0) }
        // Without anyone else, and outside a meeting, it was a voice note or a microphone test.
        guard transcript.isCall || isMeeting && !transcript.lines.isEmpty else {
            problem = "Nobody was heard on that call, so there are no notes."
            hide(after: 8)
            return
        }
        guard var note = write(transcript, notes: nil) else { problem = "The transcript couldn't be saved."; return }
        // Moved to the Trash meanwhile, it stays there.
        var isGone: Bool { !FileManager.default.fileExists(atPath: note.url.path) }
        func save(notes: String?) {
            guard !isGone, let better = write(transcript, notes: notes) else { return }
            let old = note
            note = better
            if better != old { try? FileManager.default.removeItem(at: old.url); onMoved(old, better) }
            reload()
        }
        reload()
        step = .voices
        let folders = projects(), packages = await Task.detached(priority: .utility) { ProjectWords.packages(in: folders) }.value
        let terms = names.people + words() + packages, directory = directory, staysHere = staysHere, language = locale.identifier
        let voices = Task { await CallHelper.voices(in: recorder.theirs, timeout: 300 + length) ?? [] }
        let polished = Task {
            await CallReader.lines(mine: recorder.mine, theirs: recorder.theirs, quick: quick, voices: voices, start: call.start, length: length, names: names, terms: terms, locale: locale)
        }
        // Going through the recording again takes longer the longer the call was, so the notes don't wait for it: what matters in them
        // was heard well enough the first time. Apple's small model isn't that forgiving.
        var notes: String?
        if !staysHere, transcript.plainText.count > 200 {
            // Who said it matters more than waiting a moment.
            if !names.isClear, let turns = await voices.value(within: .seconds(12)), !turns.isEmpty {
                transcript = call
                CallHearing(mine: quick[0], theirs: quick[1], turns: names.corrected(turns)).lines(start: call.start, names: names.names(for: turns)).forEach { transcript.add($0) }
            }
            step = .notes
            let lines = transcript.cleaned
            transcript = transcript.with(await CallReader.corrected(lines, terms: terms, ordinary: CallReader.ordinary(lines, language: language), staysHere: false, directory: directory))
            notes = await CallReader.notes(transcript.lines, staysHere: false, directory: directory)
            save(notes: notes)
            if notes != nil, !isGone { isReady(note, app: call.app) }
        }
        let better = await polished.value
        if !better.isEmpty {
            transcript = call
            better.forEach { transcript.add($0) }
            let lines = transcript.cleaned
            transcript = transcript.with(await CallReader.corrected(lines, terms: terms, ordinary: CallReader.ordinary(lines, language: language), staysHere: staysHere, directory: directory))
            save(notes: notes)
        }
        guard notes == nil, !isGone else { return }
        if phase == .writing(app: call.app) { step = .notes }
        if transcript.plainText.count > 200, let notes = await CallReader.notes(transcript.lines, staysHere: staysHere, directory: directory) { save(notes: notes) }
        guard !isGone else { return }
        isReady(note, app: call.app)
    }

    private func isReady(_ note: Note, app: String) {
        reload()
        if phase == .writing(app: app) { phase = .none; live = nil }
        ready = note
        hide(after: 12)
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
            ready = nil
            problem = nil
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
