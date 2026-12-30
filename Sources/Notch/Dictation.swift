import AppKit
import ApplicationServices
import AVFoundation
import Carbon.HIToolbox
import NotchCore

/// Talking instead of typing, in any app: hold the Globe key, or press it twice. What was said goes in where the cursor is.
/// The sound never leaves the Mac, and its file is gone as soon as it has been read.
@MainActor @Observable
final class Dictation {
    enum Phase: Equatable { case off, listening, writing, copied, failed }

    private(set) var phase = Phase.off { didSet { if phase != oldValue { onChange() } } }
    private(set) var problem: String?
    let voice = CallVoice()
    var isOn = UserDefaults.standard.object(forKey: "dictates") as? Bool ?? true {
        didSet { UserDefaults.standard.set(isOn, forKey: "dictates"); watch() }
    }
    @ObservationIgnored var onChange: () -> Void = {}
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
        problem = nil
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
            guard let text, !text.isEmpty else { phase = .off; return }
            if IsSecureEventInputEnabled() { fail("Notch doesn't type into password fields."); return }
            switch await TextInsertion.insert(text) {
            case .typed: phase = .off
            case .copied: phase = .copied; settle(current)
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
        problem = reason
        phase = .failed
        settle(run)
    }

    /// Long enough to be seen.
    private func settle(_ current: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
            guard let self, current == run, phase == .copied || phase == .failed else { return }
            phase = .off
        }
    }

    func forgetProblem() { problem = nil }
}

/// One dictation, from the microphone to its words.
private final class DictationSession: @unchecked Sendable {
    private let engine = AVAudioEngine()
    private let queue = DispatchQueue(label: "dictation", qos: .userInitiated)
    private let file = FileManager.default.temporaryDirectory.appendingPathComponent("notch-\(UUID().uuidString).wav")
    private let voice: CallVoice, words: [String]
    private let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false)!
    private let better: CallHelper.Dictation?
    // Only on the queue.
    private var recording: AVAudioFile?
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
            if recording == nil { recording = try? AVAudioFile(forWriting: file, settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16000, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16]) }
            try? recording?.write(from: sound)
            length += Double(sound.frameLength) / 16000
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

    private func stop() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        queue.sync {
            isOver = true
            recording = nil
            end?()
            add = nil
            end = nil
        }
        DispatchQueue.main.async { [voice] in voice.show(.quiet) }
    }

    @MainActor
    func finish(_ microphoneIsOff: @escaping () -> Void) async -> String? {
        // The last syllable is still on its way from the microphone.
        try? await Task.sleep(for: .milliseconds(120))
        stop()
        microphoneIsOff()
        defer { try? FileManager.default.removeItem(at: file); better?.stop() }
        let (language, length) = queue.sync { (language, length) }
        guard length > 0.25 else { quick?.cancel(); return nil }
        let quickText = await quick?.value
        // Nobody spoke, and the other one would make something up.
        if let quickText, quickText.allSatisfy(\.isWhitespace) { return nil }
        // A word or two are there at once this way, and the other one has only just started.
        if length < 1.5, let quickText { return DictatedText.clean(quickText) }
        // In small steps: Xcode 26 can't make sense of this as one condition.
        var best = quickText ?? ""
        if #available(macOS 26.0, *), CallReader.languages.contains(language), let better {
            let text = await better.text(of: file, terms: words, language: language, timeout: 4 + length / 10) ?? ""
            if !text.isEmpty { best = text }
        }
        return best.isEmpty ? nil : DictatedText.clean(best)
    }

    func cancel() {
        stop()
        quick?.cancel()
        better?.stop()
        try? FileManager.default.removeItem(at: file)
    }
}

/// Puts text where the cursor is.
@MainActor
enum TextInsertion {
    enum Result { case typed, copied }

    static func insert(_ text: String) async -> Result {
        let field = focused(), board = NSPasteboard.general
        if field.map(isOther) == true {
            board.clearContents()
            board.setString(text, forType: .string)
            return .copied
        }
        let old = (board.pasteboardItems ?? []).map { item in
            let copy = NSPasteboardItem()
            for type in item.types { if let data = item.data(forType: type) { copy.setData(data, forType: type) } }
            return copy
        }
        let item = NSPasteboardItem()
        item.setString(DictatedText.joined(text, after: field.flatMap(before)), forType: .string)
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
        // Apps read it when they get to it. Then the clipboard is as it was, unless something else was copied meanwhile.
        try? await Task.sleep(for: .milliseconds(500))
        if board.changeCount == count {
            board.clearContents()
            if !old.isEmpty { board.writeObjects(old) }
        }
        return .typed
    }

    private static func focused() -> AXUIElement? {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.3)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &value) == .success, let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    /// Certainly nothing to type into. Many apps don't say, and then it's worth a try.
    private static func isOther(_ element: AXUIElement) -> Bool {
        var role: CFTypeRef?, canSet = DarwinBoolean(false)
        AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &role)
        guard let role = role as? String, [kAXButtonRole, kAXListRole, kAXOutlineRole, kAXTableRole, kAXRowRole, kAXCellRole, kAXImageRole, kAXWindowRole, kAXCheckBoxRole, kAXMenuItemRole, "AXCollection"].contains(role) else { return false }
        AXUIElementIsAttributeSettable(element, kAXSelectedTextAttribute as CFString, &canSet)
        return !canSet.boolValue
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
