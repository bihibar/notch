import AVFoundation
import NotchCore

/// Listens for as long as the conversation lasts, and hands over each thing the user says as soon as they pause.
@available(macOS 26.0, *)
@MainActor
final class LiveListener {
    /// What's been heard so far of the current sentence.
    var onText: (String) -> Void = { _ in }
    var onLevel: (Double) -> Void = { _ in }
    var onUtterance: (String) -> Void = { _ in }
    var words: [String] = []

    /// Takes audio on the audio thread, and may be swapped for the next one between two buffers.
    private final class Feed: @unchecked Sendable {
        private let lock = NSLock()
        private var stream: SpeechStream?
        private var voice: NearVoice
        /// The last moment before the user's voice was recognized, for the start of their first word.
        private var recent: [AVAudioPCMBuffer] = []

        init(_ voice: NearVoice) {
            self.voice = voice
            self.voice.begin()
        }

        var known: NearVoice { lock.withLock { voice } }

        /// Only what the user says goes on to the recognizer. While nobody does, it has nothing to do.
        func add(_ buffer: AVAudioPCMBuffer) -> NearVoice.Sound {
            lock.withLock {
                let length = Int(buffer.frameLength), seconds = Double(length) / buffer.format.sampleRate
                var sum: Float = 0
                if let samples = buffer.floatChannelData?[0] { for i in 0..<length { sum += samples[i] * samples[i] } }
                let sound = voice.add(power: (sum / Float(max(1, length))).squareRoot(), seconds: seconds)
                if sound == .nothing {
                    recent.append(buffer)
                    if recent.count > max(1, Int(0.35 / max(0.001, seconds))) { recent.removeFirst() }
                } else {
                    recent.forEach { stream?.add($0) }
                    recent = []
                    stream?.add(buffer)
                }
                return sound
            }
        }
        func swap(_ new: SpeechStream?) -> SpeechStream? { lock.withLock { defer { stream = new }; return stream } }
    }

    private let engine = AVAudioEngine()
    /// How loud the user is stays known from one conversation to the next.
    private static var voice = NearVoice()
    private let feed = Feed(LiveListener.voice)
    private var locale: Locale?
    private var observer: NSObjectProtocol?
    private var timer: Timer?
    private var run = 0

    private var settled = ""
    private var changing = ""
    /// Pieces whose last words haven't arrived.
    private var unfinished = 0
    private var lastSound = Date.distantPast
    private var soundSinceSwap = 0.0

    private var text: String { (settled + " " + changing).split(whereSeparator: \.isWhitespace).joined(separator: " ") }

    func start(locale: Locale) throws {
        stop()
        self.locale = locale
        run += 1
        reset()
        next()
        try startEngine()
        // Headphones connected or removed.
        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.locale != nil else { return }
                self.restart()
            }
        }
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.check() } }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// They can take a moment until they're really there.
    private func restart(tries: Int = 8) {
        guard locale != nil else { return }
        engine.inputNode.removeTap(onBus: 0)
        guard (try? startEngine()) == nil, tries > 0 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in self?.restart(tries: tries - 1) }
    }

    func stop() {
        run += 1
        locale = nil
        timer?.invalidate()
        timer = nil
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        feed.swap(nil)?.cancel()
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        Self.voice = feed.known
    }

    /// Forgets what was heard so far, such as the reply coming out of the speakers.
    func discard() {
        run += 1
        reset()
        feed.swap(nil)?.cancel()
        next()
    }

    private func startEngine() throws {
        let microphone = engine.inputNode, format = microphone.outputFormat(forBus: 0)
        guard format.channelCount > 0, format.sampleRate > 0 else { throw Listener.Failure.unavailable }
        microphone.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in self?.hear(buffer) }
        engine.prepare()
        do { try engine.start() } catch { throw Listener.Failure.unavailable }
    }

    nonisolated func hear(_ buffer: AVAudioPCMBuffer) {
        let sound = feed.add(buffer), level = sound == .nothing ? 0 : Listener.level(buffer), length = Double(buffer.frameLength) / buffer.format.sampleRate
        DispatchQueue.main.async { MainActor.assumeIsolated { self.received(sound, level: level, length: length) } }
    }

    private func reset() {
        settled = ""
        changing = ""
        unfinished = 0
        soundSinceSwap = 0
    }

    /// A new stream takes over with the next buffer, so nothing said in between is lost.
    private func next() {
        guard let locale else { return }
        let stream = SpeechStream(locale: locale, words: words), current = run
        soundSinceSwap = 0
        feed.swap(stream)?.finish()
        unfinished += 1
        Task { [weak self] in
            do {
                for try await piece in stream.pieces {
                    guard let self, current == run else { return }
                    if piece.isFinal { settled += " " + piece.text; changing = "" } else { changing = piece.text }
                    onText(text)
                }
            } catch {}
            guard let self, current == run else { return }
            unfinished -= 1
        }
    }

    private func received(_ sound: NearVoice.Sound, level: Double, length: Double) {
        guard locale != nil else { return }
        if sound == .speaking {
            lastSound = Date()
            soundSinceSwap += length
        }
        onLevel(level)
    }

    private func check() {
        let pause = Date().timeIntervalSince(lastSound)
        // At the first short pause, have the recognizer settle its last words. That takes about a tenth of a second.
        if pause > 0.25, soundSinceSwap > 0.12 { next() }
        guard unfinished <= 1, changing.isEmpty, !text.isEmpty, pause >= LiveTalk.pause(after: text) else { return }
        let said = text
        settled = ""
        onUtterance(said)
    }
}
