import AVFoundation
import NotchCore
import Speech

/// Turns speech into text, and decides when the user has finished talking.
final class Listener {
    enum Failure: LocalizedError {
        case notAllowed, unavailable
        var errorDescription: String? {
            switch self {
            case .notAllowed: return "To talk to Notch, allow Microphone and Speech Recognition in System Settings > Privacy & Security."
            case .unavailable: return "Voice isn't available right now. You can type instead."
            }
        }
    }

    /// All called on the main queue.
    var onText: (String) -> Void = { _ in }
    var onLevel: (Double) -> Void = { _ in }
    /// The user stopped talking. False when nothing was heard.
    var onEnd: (_ heard: Bool) -> Void = { _ in }

    /// Names worth recognizing, such as repositories.
    var words: [String] = []

    // Made on first use, so the audio system isn't loaded for people who type or never ask.
    private lazy var engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    /// Ends the macOS 26 recognizer.
    private var endStream: (() -> Void)?
    /// Bumped on every start and stop, so late results from an earlier one are ignored.
    private var run = 0
    private var isRunning = false
    private var silence: Timer?
    private var heard = false
    private var text = ""
    private var quiet = 1.0
    private var lastSound = Date.distantPast
    private var locale: Locale?

    static func requestAccess() async -> Bool {
        // The macOS 26 recognizer stays on the Mac and needs only the microphone.
        if #available(macOS 26.0, *) { return await AVCaptureDevice.requestAccess(for: .audio) }
        return await requestRecognition() ? await AVCaptureDevice.requestAccess(for: .audio) : false
    }

    private static func requestRecognition() async -> Bool {
        await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0 == .authorized) }
        }
    }

    /// Finds the best recognizer. The first time, that may mean downloading Apple's model; until then the older one is used.
    @MainActor func prepare() async throws {
        guard #available(macOS 26.0, *) else { return }
        if locale == nil {
            let search = Task { @MainActor in self.locale = await SpeechStream.readyLocale() }
            // Normally instant. Don't keep the user waiting for a download.
            _ = await withTaskGroup(of: Void.self) { group in
                group.addTask { await search.value }
                group.addTask { try? await Task.sleep(for: .seconds(1)) }
                await group.next()
                group.cancelAll()
            }
        }
        if locale == nil, await !Self.requestRecognition() { throw Failure.notAllowed }
    }

    /// Call on the main queue.
    func start() throws {
        stop()
        run += 1
        let current = run
        let microphone = engine.inputNode
        let format = microphone.outputFormat(forBus: 0)
        guard format.channelCount > 0, format.sampleRate > 0 else { throw Failure.unavailable }
        heard = false
        text = ""
        quiet = 1
        lastSound = Date()

        let feed: (AVAudioPCMBuffer) -> Void
        if #available(macOS 26.0, *), let locale {
            let stream = SpeechStream(locale: locale, isLive: true, words: words)
            endStream = { stream.cancel() }
            feed = { stream.add($0) }
            Task { @MainActor [weak self] in
                var settled = ""
                do {
                    for try await piece in stream.pieces {
                        if piece.isFinal { settled += piece.text }
                        self?.received(piece.isFinal ? settled : settled + piece.text, run: current)
                    }
                } catch {}
                self?.finish(run: current)
            }
        } else {
            feed = try startOlderRecognizer(run: current)
        }

        microphone.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            feed(buffer)
            let level = Self.level(buffer)
            DispatchQueue.main.async { self?.received(level: level, run: current) }
        }
        isRunning = true
        engine.prepare()
        do { try engine.start() } catch {
            stop()
            throw Failure.unavailable
        }
        wait(8)
    }

    private func startOlderRecognizer(run current: Int) throws -> (AVAudioPCMBuffer) -> Void {
        guard let recognizer = SFSpeechRecognizer() ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US")),
              recognizer.isAvailable else { throw Failure.unavailable }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        request.contextualStrings = words
        // Keeps audio on the Mac whenever the language supports it.
        request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
        self.request = request
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString ?? ""
            let isOver = result?.isFinal ?? false || error != nil
            DispatchQueue.main.async {
                self?.received(text, run: current)
                if isOver { self?.finish(run: current) }
            }
        }
        return { request.append($0) }
    }

    func stop() {
        run += 1
        silence?.invalidate()
        silence = nil
        guard isRunning || request != nil || endStream != nil else { return }
        isRunning = false
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        request = nil
        task?.cancel()
        task = nil
        endStream?()
        endStream = nil
    }

    private func received(_ new: String, run: Int) {
        let new = new.trimmingCharacters(in: .whitespacesAndNewlines)
        guard run == self.run, !new.isEmpty, new != text else { return }
        text = new
        heard = true
        onText(new)
        // A finished sentence is probably the end. Mid-sentence, leave time to think.
        wait(".?!".contains(new.last ?? " ") ? 1.1 : 1.8)
    }

    private func received(level: Double, run: Int) {
        guard run == self.run else { return }
        // The quietest recent level is the room; clearly above it is a voice.
        quiet = min(level, quiet + 0.002)
        if level > quiet + 0.25 { lastSound = Date() }
        onLevel(level)
    }

    private func finish(run: Int) {
        guard run == self.run else { return }
        let heard = heard
        stop()
        onEnd(heard)
    }

    private func wait(_ seconds: TimeInterval, extended: Int = 0) {
        silence?.invalidate()
        let current = run
        let timer = Timer(timeInterval: seconds, repeats: false) { [weak self] _ in
            guard let self else { return }
            // Still talking, but the words haven't come through yet.
            if heard, extended < 6, Date().timeIntervalSince(lastSound) < 0.6 { wait(0.6, extended: extended + 1) } else { finish(run: current) }
        }
        RunLoop.main.add(timer, forMode: .common)
        silence = timer
    }

    /// Loudness from 0 to 1.
    static func level(_ buffer: AVAudioPCMBuffer) -> Double {
        guard let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return 0 }
        var sum: Float = 0
        for i in 0..<Int(buffer.frameLength) { sum += samples[i] * samples[i] }
        let decibels = 10 * log10(max(sum / Float(buffer.frameLength), 1e-10))
        return Double(min(1, max(0, (decibels + 55) / 40)))
    }
}

/// Reads replies aloud, sentence by sentence as they arrive.
final class Speaker: NSObject, AVSpeechSynthesizerDelegate {
    /// Everything said since the last `stop`, to tell it from the user's voice.
    private(set) var said = ""
    private(set) var waiting = 0
    var onQuiet: () -> Void = {}
    var isSpeaking: Bool { waiting > 0 }
    private var synthesizer: AVSpeechSynthesizer?
    private var chunker = SentenceChunker()

    func add(_ text: String) { chunker.add(text).forEach(speak) }
    func finish() { chunker.finish().map(speak) }
    func stop() {
        chunker = SentenceChunker()
        said = ""
        waiting = 0
        synthesizer?.stopSpeaking(at: .immediate)
    }

    private func speak(_ sentence: String) {
        let utterance = AVSpeechUtterance(string: sentence)
        // The voice chosen in System Settings > Accessibility > Spoken Content.
        utterance.prefersAssistiveTechnologySettings = true
        let synthesizer = synthesizer ?? AVSpeechSynthesizer()
        self.synthesizer = synthesizer
        synthesizer.delegate = self
        said += " " + sentence
        waiting += 1
        synthesizer.speak(utterance)
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        DispatchQueue.main.async { [self] in
            guard waiting > 0 else { return }
            waiting -= 1
            if waiting == 0 { onQuiet() }
        }
    }
}
