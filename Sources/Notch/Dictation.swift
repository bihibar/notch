import AppKit
import ApplicationServices
import AVFoundation
import Carbon.HIToolbox
import NotchCore

/// Talking instead of typing, in any app: hold the Globe key, or press it twice. What was said goes in where the cursor is.
/// The sound never leaves the Mac, and its file is gone as soon as it has been read.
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

    @ObservationIgnored private var key = TalkKey()
    @ObservationIgnored private var monitors: [Any?] = []
    /// Notices other keys, only while this one is down.
    @ObservationIgnored private var others: Any?
    @ObservationIgnored private var escape: HotKey?
    @ObservationIgnored private var session: DictationSession?
    @ObservationIgnored private var run = 0

    static var isAvailable: Bool { if #available(macOS 26.0, *) { return true } else { return false } }
    /// macOS does something with the key as well, such as showing emoji.
    static var isKeyShared: Bool { CFPreferencesCopyAppValue("AppleFnUsageType" as CFString, "com.apple.HIToolbox" as CFString) as? Int != 0 }

    func start() { watch() }

    private func watch() {
        monitors.compactMap { $0 }.forEach(NSEvent.removeMonitor)
        monitors = []
        guard isOn, Self.isAvailable else { cancel(); return }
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

    private func begin() {
        guard #available(macOS 26.0, *), session == nil else { return }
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
        let new = DictationSession(voice: voice, words: words())
        TextInsertion.prepare()
        onMicrophone(true)
        do { try new.start() } catch { onMicrophone(false); fail("The microphone isn't available right now."); return }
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
        let current = run
        Task {
            let text = await session.finish { [weak self] in self?.onMicrophone(false) }
            guard current == run else { return }
            switch text {
            case .nothing: phase = .off
            case .unclear: fail("I didn't catch that. Try again a little closer.")
            case .words(let text):
                last = text
                if IsSecureEventInputEnabled() { phase = .off; show(Notice(text: text, reason: "I don't type into password fields", hasWords: true)); return }
                let isIn = await TextInsertion.insert(text)
                guard current == run else { return }
                phase = .off
                if !isIn { show(Notice(text: text, reason: "No text field was selected", hasWords: true)) }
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
            if let self, current == run, notice == new { isPinned = false }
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
    enum Result { case nothing, unclear, words(String) }
    /// What the better recognizer made of everything up to a pause.
    private struct Guess { var text: Task<String?, Never>, length: Double }

    private let engine = AVAudioEngine()
    private let queue = DispatchQueue(label: "dictation", qos: .userInitiated)
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("notch-\(UUID().uuidString)", isDirectory: true)
    private let voice: CallVoice, words: [String]
    private let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false)!
    private let better: CallHelper.Dictation?
    // Only on the queue.
    private var samples = Data()
    private var loudness = SpeechLevel()
    /// In seconds of sound: how much of it was speech, and when that was last.
    private var spoken = 0.0, lastSpoken = 0.0
    private var guess: Guess?
    private var files = 0
    private var converter: Converter
    private var add: ((AVAudioPCMBuffer) -> Void)?, end: (() -> Void)?
    private var early: [AVAudioPCMBuffer] = []
    private var isOver = false
    private var lastSound = Date()
    private var length = 0.0

    private var quick: Task<String?, Never>?
    private var language = "en"
    private var observer: NSObjectProtocol?

    init(voice: CallVoice, words: [String]) {
        self.voice = voice
        self.words = words
        converter = Converter(to: format)
        let info = ProcessInfo.processInfo
        // Apple's recognizer does it alone while the Mac has nothing to spare.
        better = info.isLowPowerModeEnabled || info.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue ? nil : CallHelper.Dictation()
    }

    /// Seconds since anything was said.
    var quiet: Double { queue.sync { Date().timeIntervalSince(lastSound) } }

    func start() throws {
        try startMicrophone()
        // Headphones connected or removed.
        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            guard let self else { return }
            engine.inputNode.removeTap(onBus: 0)
            try? startMicrophone()
        }
        recognize()
    }

    private func startMicrophone() throws {
        let microphone = engine.inputNode, format = microphone.outputFormat(forBus: 0)
        guard format.channelCount > 0, format.sampleRate > 0 else { throw Listener.Failure.unavailable }
        microphone.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in self?.hear(buffer) }
        engine.prepare()
        try engine.start()
    }

    func hear(_ buffer: AVAudioPCMBuffer) {
        queue.async { [self] in
            guard !isOver, let sound = converter.convert(buffer) else { return }
            let count = Int(sound.frameLength), values = UnsafeBufferPointer(start: sound.floatChannelData![0], count: count), seconds = Double(count) / 16000
            values.map { Int16(max(-1, min(1, $0)) * 32767) }.withUnsafeBytes { samples.append(contentsOf: $0) }
            length += seconds
            let power = (values.reduce(0) { $0 + $1 * $1 } / Float(max(1, count))).squareRoot()
            if loudness.add(power: power, seconds: seconds) > 0 {
                spoken += seconds
                lastSpoken = length
            } else if length - lastSpoken > 0.22, spoken > 0.2, (guess?.length ?? 0) < lastSpoken, length < 90, better?.isLoaded == true {
                // A pause could be the end. Having it read by then is what makes it feel instant.
                read()
            }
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

    /// On the queue: has everything so far turned into words.
    private func read() {
        guard let better else { return }
        files += 1
        let file = folder.appendingPathComponent("\(files).wav"), language = language, words = words, limit = 3 + length / 12
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard (try? WaveFile.data(samples).write(to: file)) != nil else { return }
        guess = Guess(text: Task.detached(priority: .userInitiated) {
            defer { try? FileManager.default.removeItem(at: file) }
            return await better.text(of: file, terms: words, language: language, timeout: limit)
        }, length: length)
    }

    private func stop() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        queue.sync {
            isOver = true
            end?()
            add = nil
            end = nil
        }
        DispatchQueue.main.async { [voice] in voice.show(.quiet) }
    }

    @MainActor
    func finish(_ microphoneIsOff: @escaping () -> Void) async -> Result {
        // The last syllable is still on its way from the microphone.
        try? await Task.sleep(for: .milliseconds(80))
        stop()
        microphoneIsOff()
        defer { better?.stop(); try? FileManager.default.removeItem(at: folder) }
        let (language, length, spoken) = queue.sync { (self.language, self.length, self.spoken) }
        guard length > 0.25 else { quick?.cancel(); return .nothing }
        // Nobody spoke, and the better one would make something up.
        if spoken < 0.15 {
            let text = DictatedText.clean(await quick?.value ?? "")
            return text.isEmpty ? .nothing : .words(text)
        }
        var knows = false
        if #available(macOS 26.0, *) { knows = CallReader.languages.contains(language) }
        // A word or two are there sooner from Apple's, while the better one is still starting.
        if knows, better?.isLoaded == true || length > 3 {
            let guess: Guess? = queue.sync {
                if (self.guess?.length ?? 0) < lastSpoken { read() }
                return self.guess
            }
            if let text = await guess?.text.value.map(DictatedText.clean), !text.isEmpty { return .words(text) }
        }
        var text = DictatedText.clean(await quick?.value ?? "")
        if text.isEmpty, knows, let guess: Guess = queue.sync(execute: { if self.guess == nil { read() }; return self.guess }) { text = DictatedText.clean(await guess.text.value ?? "") }
        return text.isEmpty ? .unclear : .words(text)
    }

    func cancel() {
        stop()
        quick?.cancel()
        better?.stop()
        try? FileManager.default.removeItem(at: folder)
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

    /// Browsers and apps made like them only say what's selected once they're asked to. That takes them a moment.
    static func prepare() {
        guard let app = NSWorkspace.shared.frontmostApplication else { return }
        AXUIElementSetAttributeValue(AXUIElementCreateApplication(app.processIdentifier), "AXManualAccessibility" as CFString, kCFBooleanTrue)
        // Describing itself all the time is work for an app.
        prepared += 1
        let current = prepared
        DispatchQueue.main.asyncAfter(deadline: .now() + 90) {
            if current == prepared { AXUIElementSetAttributeValue(AXUIElementCreateApplication(app.processIdentifier), "AXManualAccessibility" as CFString, kCFBooleanFalse) }
        }
    }

    private static var prepared = 0

    static func insert(_ text: String) async -> Bool {
        let field = focused(), place = field.map(kind) ?? .unknown
        if case .nowhere = place { return false }
        let board = NSPasteboard.general
        let old = (board.pasteboardItems ?? []).map { item in
            let copy = NSPasteboardItem()
            for type in item.types { if let data = item.data(forType: type) { copy.setData(data, forType: type) } }
            return copy
        }
        let offer = Offer(DictatedText.joined(text, after: field.flatMap(before))), item = NSPasteboardItem()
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
        if case .field = place { return offer.isTaken }
        return field == nil && offer.isTaken
    }

    private static func focused() -> AXUIElement? {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.3)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &value) == .success, let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private static func kind(_ element: AXUIElement) -> Place {
        var role: CFTypeRef?, canSet = DarwinBoolean(false)
        AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &role)
        AXUIElementIsAttributeSettable(element, kAXSelectedTextAttribute as CFString, &canSet)
        guard let role = role as? String else { return .unknown }
        if canSet.boolValue || [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole].contains(role) { return .field }
        return [kAXButtonRole, kAXListRole, kAXOutlineRole, kAXTableRole, kAXRowRole, kAXCellRole, kAXImageRole, kAXCheckBoxRole, kAXMenuItemRole, "AXCollection", "AXLink"].contains(role) ? .nowhere : .unknown
    }

    /// The character in front of the cursor.
    private static func before(_ element: AXUIElement) -> Character? {
        var value: CFTypeRef?, range = CFRange()
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &value) == .success, let value, CFGetTypeID(value) == AXValueGetTypeID(),
              AXValueGetValue(value as! AXValue, .cfRange, &range), range.location > 0 else { return nil }
        var one = CFRange(location: range.location - 1, length: 1), text: CFTypeRef?
        guard let parameter = AXValueCreate(.cfRange, &one),
              AXUIElementCopyParameterizedAttributeValue(element, kAXStringForRangeParameterizedAttribute as CFString, parameter, &text) == .success else { return nil }
        return (text as? String)?.first
    }
}
