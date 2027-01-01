import AppKit
import ApplicationServices
import AVFoundation
import Carbon.HIToolbox
import NotchCore
import os

/// Talking instead of typing, in any app: hold the Globe key, or press it twice. What was said goes in where the cursor is.
/// The sound never leaves the Mac, and none of it is kept or written to a file.
@MainActor @Observable
final class Dictation {
    enum Phase: Equatable { case off, listening, writing, failed }

    /// Words that didn't go in anywhere, or why there are none. Shown until they're taken care of.
    struct Notice: Equatable {
        var text: String
        var reason: String
        var hasWords: Bool
    }

    private(set) var phase = Phase.off { didSet { if phase != oldValue { onChange() } } }
    /// What was said last, so it's never lost.
    private(set) var last = ""
    private(set) var notice: Notice?
    /// The notice has the panel to itself.
    private(set) var isShowing = false
    /// And keeps it open, even with the pointer elsewhere.
    private(set) var isPinned = false { didSet { if isPinned != oldValue { onPinned() } } }
    let voice = CallVoice()
    var isOn = UserDefaults.standard.object(forKey: "dictates") as? Bool ?? true {
        didSet { UserDefaults.standard.set(isOn, forKey: "dictates"); watch() }
    }
    @ObservationIgnored var onChange: () -> Void = {}
    @ObservationIgnored var onPinned: () -> Void = {}
    /// The microphone goes on or off.
    @ObservationIgnored var onMicrophone: (Bool) -> Void = { _ in }
    @ObservationIgnored var canStart: () -> Bool = { true }
    @ObservationIgnored var words: () -> [String] = { [] }
    /// Someone else wants what was said. Then it isn't typed.
    @ObservationIgnored var keeps: (String) -> Bool = { _ in false }

    @ObservationIgnored private var key = TalkKey()
    @ObservationIgnored private var monitors: [Any?] = []
    /// Notices other keys, only while this one is down.
    @ObservationIgnored private var others: Any?
    @ObservationIgnored private var escape: HotKey?
    /// Types the last dictation again: ⌃⌥V, which neither macOS nor the usual apps use.
    @ObservationIgnored private var again: HotKey?
    @ObservationIgnored private var lastLanguage = "en"
    /// Words the user corrected after they were typed, and short forms of their own, in a file they can edit.
    @ObservationIgnored private var learned = LearnedWords()
    /// What was typed last and where, to see once whether the user corrected it.
    @ObservationIgnored private var typed: (text: String, place: TextInsertion.Target)?
    /// The word that was learned last, for whoever wants to say so.
    private(set) var learnedWord: String?
    private nonisolated static let wordsFile = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".notch/words.txt")
    @ObservationIgnored private var session: DictationSession?
    @ObservationIgnored private var run = 0

    static var isAvailable: Bool { if #available(macOS 26.0, *) { return true } else { return false } }
    /// macOS does something with the key as well, such as showing emoji.
    static var isKeyShared: Bool { CFPreferencesCopyAppValue("AppleFnUsageType" as CFString, "com.apple.HIToolbox" as CFString) as? Int != 0 }

    /// Apple's model is on this Mac. Until then the first words would come to nothing.
    static var isReady: Bool { if #available(macOS 26.0, *) { return SpeechStream.isReady } else { return false } }
    static func prepare() { if #available(macOS 26.0, *) { Task { _ = await SpeechStream.readyLocale() } } }

    func start() {
        watch()
        // The first question to the spell checker takes ten times as long as any after it.
        DispatchQueue.main.async { _ = Self.isWord("a") }
    }

    /// In the dictionary.
    static func isWord(_ word: String) -> Bool {
        NSSpellChecker.shared.checkSpelling(of: word, startingAt: 0, language: "en", wrap: false, inSpellDocumentWithTag: 0, wordCount: nil).location == NSNotFound
    }

    private func watch() {
        monitors.compactMap { $0 }.forEach(NSEvent.removeMonitor)
        monitors = []
        again = nil
        guard isOn, Self.isAvailable else { cancel(); return }
        again = HotKey(key: kVK_ANSI_V, modifiers: controlKey | optionKey) { [weak self] in DispatchQueue.main.async { self?.typeAgain() } }
        read()
        monitors = [
            NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] in self?.changed($0) },
            NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] in self?.changed($0); return $0 },
        ]
    }

    // MARK: The key

    private func changed(_ event: NSEvent) {
        guard event.keyCode == kVK_Function else {
            if key.isOn, !event.modifierFlags.isDisjoint(with: [.command, .control, .option, .shift]) { act(key.otherKey()) }
            return
        }
        pressed(event.modifierFlags.contains(.function), at: event.timestamp, alone: event.modifierFlags.isDisjoint(with: [.command, .control, .option, .shift]))
    }

    private func pressed(_ isDown: Bool, at time: TimeInterval, alone: Bool = true) {
        if isDown {
            guard phase != .writing, alone, phase == .listening || canStart() else { return }
            act(key.press(at: time))
            // The second press, after a tap too short to begin with.
            if key.isLocked, phase != .listening { begin() }
        } else {
            stopWatchingOthers()
            act(key.release(at: time))
            DispatchQueue.main.asyncAfter(deadline: .now() + TalkKey.pause + 0.01) { [weak self] in
                guard let self else { return }
                act(key.settle(at: ProcessInfo.processInfo.systemUptime))
            }
        }
    }

    private func act(_ action: TalkKey.Action?) {
        switch action {
        case .start:
            others = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown, .systemDefined]) { [weak self] event in
                guard let self, event.type == .keyDown || event.subtype.rawValue == 8 else { return }
                stopWatchingOthers()
                act(key.otherKey())
            }
            // Shortcuts with this key are over sooner than this, and don't need the microphone.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
                guard let self, key.isOn, phase != .listening else { return }
                begin()
            }
        case .finish: finish()
        case .cancel: cancel()
        case nil: break
        }
    }

    private func stopWatchingOthers() {
        if let others { NSEvent.removeMonitor(others) }
        others = nil
    }

    // MARK: Listening

    /// The file may have been edited.
    private func read() {
        Task {
            let text = await Task.detached { (try? String(contentsOf: Self.wordsFile, encoding: .utf8)) ?? "" }.value
            learned = LearnedWords(text)
        }
    }

    /// Looks once at the field the last dictation went into. Asking it can take a moment, so that's done elsewhere.
    private func learn() {
        guard let typed else { return }
        self.typed = nil
        Task {
            guard let field = await Task.detached(operation: { typed.place.text }).value else { return }
            switch learned.learn(typed: typed.text, field: field, isWord: Self.isWord) {
            case .learned(let word): learnedWord = word
            case .forgot: learnedWord = nil
            case nil: return
            }
            let text = learned.text
            Task.detached {
                try? FileManager.default.createDirectory(at: Self.wordsFile.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? Data(text.utf8).write(to: Self.wordsFile, options: .atomic)
            }
        }
    }

    private func typeAgain() {
        guard phase == .off, !last.isEmpty, !IsSecureEventInputEnabled() else { return }
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier, text = last, language = lastLanguage
        Task { _ = await TextInsertion.insert(text, language: language, into: await Task.detached { TextInsertion.Target(in: front) }.value) }
    }

    private func begin() {
        guard #available(macOS 26.0, *), session == nil else { return }
        learn()
        read()
        close()
        notice = nil
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: break
        case .notDetermined:
            key.reset()
            Task { _ = await SystemPrompt.allowing { await AVCaptureDevice.requestAccess(for: .audio) } }
            return
        default: fail("To dictate, allow Notch to use the microphone in System Settings, under Privacy & Security."); return
        }
        run += 1
        let new = DictationSession(voice: voice, words: words() + learned.names)
        onMicrophone(true)
        // The microphone comes first, so that no syllable waits for anything else.
        new.start { [weak self] in
            guard let self, session === new else { return }
            cancel()
            fail("The microphone isn't available right now.")
        }
        TextInsertion.prepare()
        listen(new)
    }

    private func listen(_ new: DictationSession) {
        session = new
        phase = .listening
        escape = HotKey(key: kVK_Escape, modifiers: 0) { [weak self] in DispatchQueue.main.async { self?.cancel() } }
        forget(run)
    }

    /// One that was left on ends by itself.
    private func forget(_ current: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            guard let self, current == run, let session else { return }
            if session.quiet > 60 { finish() } else { forget(current) }
        }
    }

    private func finish() {
        key.reset(unlessDown: true)
        guard let session, phase == .listening else { return }
        self.session = nil
        escape = nil
        phase = .writing
        let current = run, front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        // The words belong where the cursor is now, not where it is once they've been read.
        let place = Task.detached { TextInsertion.Target(in: front) }
        Task {
            let text = await session.finish { [weak self] in self?.onMicrophone(false) }
            guard current == run else { return }
            switch text {
            case .nothing: phase = .off
            case .unclear: fail(Self.isReady ? "I didn't catch that. Try again a little closer." : "Dictation is still getting ready. Try again in a minute.")
            case .words(let heard, let language):
                let text = learned.applied(to: heard)
                (last, lastLanguage) = (text, language)
                if keeps(text) { phase = .off; return }
                if IsSecureEventInputEnabled() { phase = .off; show(Notice(text: text, reason: "I don't type into password fields", hasWords: true)); return }
                let field = await TextInsertion.insert(text, language: language, into: await place.value)
                guard current == run else { return }
                phase = .off
                guard let field else { show(Notice(text: text, reason: AXIsProcessTrusted() ? "No text field was selected" : "To type it for you, I need Accessibility", hasWords: true)); return }
                // In half a minute, or at the next dictation, whichever comes first.
                typed = (text, field)
                DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in if self?.typed?.text == text { self?.learn() } }
            }
        }
    }

    private func cancel() {
        stopWatchingOthers()
        key.reset(unlessDown: true)
        guard let session else { return }
        run += 1
        self.session = nil
        escape = nil
        session.cancel()
        onMicrophone(false)
        phase = .off
    }

    private func fail(_ reason: String) {
        key.reset(unlessDown: true)
        phase = .failed
        show(Notice(text: reason, reason: "", hasWords: false))
        settle(run)
    }

    // MARK: Words that are kept

    private func show(_ new: Notice) {
        notice = new
        isShowing = true
        isPinned = true
        let current = run
        // Whoever points at it can take longer.
        DispatchQueue.main.asyncAfter(deadline: .now() + (new.hasWords ? 12 : 4)) { [weak self] in
            guard let self, current == run, notice == new else { return }
            isPinned = false
            // Read by now. Whoever is still pointing at the panel gets back what was there before.
            guard !new.hasWords else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                guard let self, current == run, notice == new, isShowing else { return }
                isShowing = false
                notice = nil
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 900) { [weak self] in
            if let self, current == run, notice == new, !isShowing { notice = nil }
        }
    }

    /// Done with it.
    func close() {
        if isShowing || isPinned { isPinned = false }
        notice = nil
    }

    func copy() {
        let text = notice?.hasWords == true ? notice?.text ?? last : last
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    /// Out of sight. Words nobody took yet wait on the front page.
    func didClose() {
        isShowing = false
        if notice?.hasWords == false { notice = nil }
    }

    /// Long enough to be seen.
    private func settle(_ current: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
            guard let self, current == run, phase == .failed else { return }
            phase = .off
        }
    }
}

/// One dictation, from the microphone to its words.
private final class DictationSession: @unchecked Sendable {
    enum Result { case nothing, unclear, words(String, language: String) }

    private let engine = AVAudioEngine()
    private let queue = DispatchQueue(label: "dictation", qos: .userInitiated)
    private let voice: CallVoice, words: [String]
    private let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false)!
    private let better: CallHelper.Dictation?
    // Only on the queue.
    private var pace = DictationPace()
    /// What the better recognizer makes of everything up to the last pause.
    private var guess: Task<String?, Never>?
    private var converter: Converter
    private var add: ((AVAudioPCMBuffer) -> Void)?, end: (() -> Void)?
    private var early: [AVAudioPCMBuffer] = []
    private var isOver = false
    private var lastSound = Date()

    private var quick: Task<String?, Never>?
    private var language = "en"
    private var observer: NSObjectProtocol?

    @MainActor
    init(voice: CallVoice, words: [String]) {
        self.voice = voice
        self.words = words
        converter = Converter(to: format)
        let info = ProcessInfo.processInfo
        // Apple's recognizer does it alone while the Mac has nothing to spare.
        better = info.isLowPowerModeEnabled || info.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue ? nil : CallHelper.Dictation.start()
    }

    /// Seconds since anything was said.
    var quiet: Double { queue.sync { Date().timeIntervalSince(lastSound) } }

    /// Starting the microphone takes a moment, which the main thread hasn't.
    func start(failed: @escaping @MainActor () -> Void) {
        queue.async { [self] in
            do { try startMicrophone() } catch { Task { @MainActor in failed() } }
        }
        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { [weak self] _ in
            self?.queue.async { self?.resume() }
        }
        recognize()
    }

    /// On the queue.
    private func startMicrophone() throws {
        let microphone = engine.inputNode, format = microphone.outputFormat(forBus: 0)
        guard format.channelCount > 0, format.sampleRate > 0 else { throw Listener.Failure.unavailable }
        microphone.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in self?.hear(buffer) }
        engine.prepare()
        try engine.start()
    }

    /// On the queue: headphones were connected or removed. The new microphone may take seconds to be there.
    private func resume(tries: Int = 8) {
        guard !isOver else { return }
        engine.inputNode.removeTap(onBus: 0)
        guard (try? startMicrophone()) == nil, tries > 0 else { return }
        queue.asyncAfter(deadline: .now() + 1) { [weak self] in self?.resume(tries: tries - 1) }
    }

    private func on<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { done in queue.async { done.resume(returning: work()) } }
    }

    func hear(_ buffer: AVAudioPCMBuffer) {
        queue.async { [self] in
            guard !isOver, let sound = converter.convert(buffer) else { return }
            let count = Int(sound.frameLength), values = UnsafeBufferPointer(start: sound.floatChannelData![0], count: count)
            if knows { better?.add(values.map { Int16(max(-1, min(1, $0)) * 32767) }.withUnsafeBytes { Data($0) }) }
            let power = (values.reduce(0) { $0 + $1 * $1 } / Float(max(1, count))).squareRoot()
            // A pause could be the end. Having it read by then is what makes it feel instant.
            if pace.add(power: power, seconds: Double(count) / 16000), better?.isLoaded == true { read() }
            voice.add(sound, isUser: true)
            if Listener.level(sound) > 0.35 { lastSound = Date() }
            if let add { add(sound) } else { early.append(sound) }
        }
    }

    /// Apple's recognizer goes along while the user talks. What was said before it was there comes first.
    func recognize() {
        guard #available(macOS 26.0, *) else { return }
        quick = Task { [self] in
            guard let locale = await SpeechStream.readyLocale() else { return nil }
            let stream = SpeechStream(locale: locale, words: words)
            queue.sync {
                language = locale.language.languageCode?.identifier ?? "en"
                early.forEach(stream.add)
                early = []
                if isOver { stream.finish() } else { add = stream.add; end = stream.finish }
            }
            var text = ""
            do { for try await piece in stream.pieces where piece.isFinal { text += " " + piece.text } } catch {}
            return text
        }
    }

    /// On the queue: the better recognizer knows the language.
    private var knows: Bool { if #available(macOS 26.0, *) { CallReader.languages.contains(language) } else { false } }

    /// On the queue: has what was said since the last finished sentence turned into words. The sentences before it are kept as they were read.
    private func read() {
        guard let better, knows else { return }
        let settled = pace.settled, from = pace.from, language = language, words = words, limit = 3 + (pace.length - from) / 12
        pace.willRead()
        guess = Task.detached(priority: .userInitiated) { [self] in
            guard let heard = await better.words(from: from, terms: words, language: language, timeout: limit) else { return nil }
            queue.async { self.pace.settle(heard, from: from) }
            return settled + " " + heard.map(\.text).joined(separator: " ")
        }
    }

    /// On the queue.
    private func stop() {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        isOver = true
        end?()
        (add, end) = (nil, nil)
        DispatchQueue.main.async { [voice] in voice.show(.quiet) }
    }

    @MainActor
    private func forget() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
    }

    @MainActor
    func finish(_ microphoneIsOff: @escaping () -> Void) async -> Result {
        // Someone who has stopped talking gets it read at once. Otherwise the last syllable is still on its way from the microphone.
        await on { [self] () -> Void in
            let isReady: Bool = self.better?.isLoaded ?? false
            if isReady, self.pace.isBehind, self.pace.length - self.pace.lastSpoken > 0.05 { self.read() }
        }
        try? await Task.sleep(for: .milliseconds(80))
        forget()
        let (language, pace, knows) = await on { [self] () -> (String, DictationPace, Bool) in
            stop()
            return (self.language, self.pace, self.knows)
        }
        microphoneIsOff()
        defer { better?.rest(didRead: true) }
        func tidy(_ text: String?) -> String { DictatedText.tidy(text ?? "", language: language, names: words) }
        guard pace.length > 0.25 else { quick?.cancel(); return .nothing }
        // Apple's may still be fetching its model. Words that come much later would land wherever the user is by then.
        let limit = 5 + pace.spoken / 4
        // Nobody spoke, and the better one would make something up.
        if pace.spoken < 0.15 {
            let text = tidy(await Self.value(of: quick, within: limit))
            return text.isEmpty ? .nothing : .words(text, language: language)
        }
        // A word or two are there sooner from Apple's, while the better one is still starting.
        if knows, better?.isLoaded == true || pace.length > 3 {
            let guess = await on { [self] () -> Task<String?, Never>? in
                if self.pace.isBehind { read() }
                return self.guess
            }
            if var text = await guess?.value, !tidy(text).isEmpty {
                // Apple's heard it too, and is done by now. With an accent each gets words wrong the other gets right.
                if language == "en", let other = await Self.value(of: quick, within: 0.15, cancels: false) { text = DictatedText.mended(text, with: other, isWord: Dictation.isWord) }
                return .words(tidy(text), language: language)
            }
        }
        var text = tidy(await Self.value(of: quick, within: limit))
        if text.isEmpty, knows, let guess = await on({ [self] () -> Task<String?, Never>? in if self.guess == nil { read() }; return self.guess }) { text = tidy(await guess.value) }
        return text.isEmpty ? .unclear : .words(text, language: language)
    }

    /// What a task comes to, or nil if that takes too long.
    private static func value(of task: Task<String?, Never>?, within seconds: Double, cancels: Bool = true) async -> String? {
        guard let task else { return nil }
        let isDone = OSAllocatedUnfairLock(initialState: false)
        return await withCheckedContinuation { done in
            let finish: @Sendable (String?) -> Void = { text in
                if isDone.withLock({ wasDone in defer { wasDone = true }; return !wasDone }) { done.resume(returning: text) }
            }
            Task { finish(await task.value) }
            Task {
                try? await Task.sleep(for: .seconds(seconds))
                finish(nil)
                if cancels { task.cancel() }
            }
        }
    }

    @MainActor
    func cancel() {
        forget()
        queue.async { self.stop() }
        quick?.cancel()
        better?.rest(didRead: false)
    }
}

/// Puts text where the cursor is, and says whether it got there.
@MainActor
enum TextInsertion {
    /// Hands the text over when an app comes for it. If none does, it went nowhere.
    private final class Offer: NSObject, NSPasteboardItemDataProvider {
        let text: String
        private(set) var isTaken = false
        init(_ text: String) { self.text = text }
        func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
            isTaken = true
            item.setString(text, forType: .string)
        }
    }

    private enum Place { case field, nowhere, unknown }

    /// The app in front and what has the keyboard in it. An app can take a moment to say, so it's asked off the main thread.
    struct Target: @unchecked Sendable {
        var app: pid_t?
        var field: AXUIElement?

        nonisolated init(in app: pid_t?) {
            self.app = app
            guard let app else { return }
            let element = AXUIElementCreateApplication(app)
            // Only for this element. Set on the system's, it would be the limit for everything this app ever asks another.
            AXUIElementSetMessagingTimeout(element, 0.3)
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, kAXFocusedUIElementAttribute as CFString, &value) == .success, let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return }
            let field = value as! AXUIElement
            AXUIElementSetMessagingTimeout(field, 0.3)
            self.field = field
        }

        /// What's in the field, unless it hides what's typed.
        nonisolated var text: String? {
            guard let field else { return nil }
            var subrole: CFTypeRef?, value: CFTypeRef?
            AXUIElementCopyAttributeValue(field, kAXSubroleAttribute as CFString, &subrole)
            guard subrole as? String != kAXSecureTextFieldSubrole, AXUIElementCopyAttributeValue(field, kAXValueAttribute as CFString, &value) == .success else { return nil }
            return value as? String
        }

        /// Whether the cursor is still where it was. Browsers may hand out another element for the same field, which is then of the same kind and in the same place.
        nonisolated func isSame(as other: Target) -> Bool {
            guard app == other.app else { return false }
            guard let field, let theirs = other.field, !CFEqual(field, theirs) else { return true }
            func about(_ element: AXUIElement) -> [CFTypeRef]? {
                let all = [kAXRoleAttribute, kAXPositionAttribute, kAXSizeAttribute].compactMap { name -> CFTypeRef? in
                    var value: CFTypeRef?
                    return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
                }
                return all.count == 3 ? all : nil
            }
            guard let mine = about(field), let others = about(theirs) else { return false }
            return zip(mine, others).allSatisfy { CFEqual($0, $1) }
        }
    }

    /// Browsers and apps made like them only say what's selected once they're asked to. That takes them a moment.
    static func prepare() {
        guard let app = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return }
        prepared[app, default: 0] += 1
        describe(app, true)
        // Describing itself all the time is work for an app.
        DispatchQueue.main.asyncAfter(deadline: .now() + 90) {
            prepared[app, default: 1] -= 1
            guard prepared[app] == 0 else { return }
            prepared[app] = nil
            describe(app, false)
        }
    }

    /// How many dictations of the last minute and a half each app was prepared for.
    private static var prepared: [pid_t: Int] = [:]

    private nonisolated static func describe(_ app: pid_t, _ isOn: Bool) {
        DispatchQueue.global(qos: .userInitiated).async {
            AXUIElementSetAttributeValue(AXUIElementCreateApplication(app), "AXManualAccessibility" as CFString, isOn ? kCFBooleanTrue : kCFBooleanFalse)
        }
    }

    /// `then` is where the cursor was when the user stopped talking.
    /// Gives where it went, or nil if it went nowhere.
    static func insert(_ text: String, language: String, into then: Target) async -> Target? {
        let app = NSWorkspace.shared.frontmostApplication, front = app?.processIdentifier, bundle = app?.bundleIdentifier ?? ""
        // A line break in a terminal would run what was said, and a short message isn't written with a full stop.
        let text = AppRules.isTerminal(bundle) ? DictatedText.clean(text) : AppRules.isChat(bundle) ? DictatedText.asMessage(text) : text
        let (isSame, now, place, before, isOneLine) = await Task.detached { () -> (Bool, Target, Place, String?, Bool) in
            let now = Target(in: front)
            var role: CFTypeRef?
            if let field = now.field { AXUIElementCopyAttributeValue(field, kAXRoleAttribute as CFString, &role) }
            return (now.isSame(as: then), now, now.field.map(kind) ?? .unknown, now.field.flatMap(Self.before), [kAXTextFieldRole, kAXComboBoxRole].contains(role as? String ?? ""))
        }.value
        // The user has gone elsewhere since. The words are kept rather than typed into the wrong place.
        guard isSame else { return nil }
        if case .nowhere = place { return nil }
        let field = now.field
        let board = NSPasteboard.general
        let old = (board.pasteboardItems ?? []).map { item in
            let copy = NSPasteboardItem()
            for type in item.types { if let data = item.data(forType: type) { copy.setData(data, forType: type) } }
            return copy
        }
        // A field of one line has no room for a list.
        let offer = Offer(DictatedText.joined(isOneLine ? DictatedText.clean(text) : text, after: before, language: language)), item = NSPasteboardItem()
        item.setDataProvider(offer, forTypes: [.string])
        // Clipboard managers leave these alone.
        item.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
        board.clearContents()
        board.writeObjects([item])
        let count = board.changeCount
        for isDown in [true, false] {
            let event = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: isDown)
            event?.flags = .maskCommand
            event?.post(tap: .cghidEventTap)
        }
        // A busy app gets to it later. Taking the text back too soon would paste what was copied before.
        let start = Date()
        while !offer.isTaken, Date().timeIntervalSince(start) < 1.5 { try? await Task.sleep(for: .milliseconds(20)) }
        if offer.isTaken { try? await Task.sleep(for: .milliseconds(200)) }
        // The clipboard is as it was, unless something else was copied meanwhile.
        if board.changeCount == count {
            board.clearContents()
            if !old.isEmpty { board.writeObjects(old) }
        }
        // A page may take it without having anywhere to put it.
        if case .field = place { return offer.isTaken ? now : nil }
        return field == nil && offer.isTaken ? now : nil
    }

    private nonisolated static func kind(_ element: AXUIElement) -> Place {
        var role: CFTypeRef?, canSet = DarwinBoolean(false)
        AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &role)
        AXUIElementIsAttributeSettable(element, kAXSelectedTextAttribute as CFString, &canSet)
        guard let role = role as? String else { return .unknown }
        if canSet.boolValue || [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole].contains(role) { return .field }
        return [kAXButtonRole, kAXListRole, kAXOutlineRole, kAXTableRole, kAXRowRole, kAXCellRole, kAXImageRole, kAXCheckBoxRole, kAXMenuItemRole, "AXCollection", "AXLink"].contains(role) ? .nowhere : .unknown
    }

    /// The last few characters in front of the cursor.
    private nonisolated static func before(_ element: AXUIElement) -> String? {
        var value: CFTypeRef?, range = CFRange()
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &value) == .success, let value, CFGetTypeID(value) == AXValueGetTypeID(),
              AXValueGetValue(value as! AXValue, .cfRange, &range), range.location > 0 else { return nil }
        let count = min(range.location, 3)
        var some = CFRange(location: range.location - count, length: count), text: CFTypeRef?
        guard let parameter = AXValueCreate(.cfRange, &some),
              AXUIElementCopyParameterizedAttributeValue(element, kAXStringForRangeParameterizedAttribute as CFString, parameter, &text) == .success else { return nil }
        return text as? String
    }
}
