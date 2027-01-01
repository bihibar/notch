import AVFoundation
import NotchCore
import os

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
        private var voice = NearVoice(), voicing = Voicing()
        private var device = ""
        /// The last moment before the user's voice was recognized, for the start of their first word.
        private var recent: [AVAudioPCMBuffer] = []
        /// The last second or so of everything, for when it turns out that only that was the user.
        private var latest: [AVAudioPCMBuffer] = []

        /// How loud the user is at each microphone stays known from one conversation to the next. At another one it's different.
        private static let key = "voices"

        func use(_ new: String) {
            lock.withLock {
                keep()
                (device, recent, latest, voicing) = (new, [], [], Voicing())
                voice = NearVoice(usual: (UserDefaults.standard.dictionary(forKey: Self.key) as? [String: Double])?[new])
            }
        }
        func rest() { lock.withLock { keep() } }
        private func keep() {
            guard !device.isEmpty, let own = voice.own else { return }
            var all = UserDefaults.standard.dictionary(forKey: Self.key) as? [String: Double] ?? [:]
            all[device] = own.rounded()
            UserDefaults.standard.set(all, forKey: Self.key)
        }

        /// Only what the user says goes on to the recognizer. While nobody does, it has nothing to do.
        func add(_ buffer: AVAudioPCMBuffer) -> NearVoice.Sound {
            lock.withLock {
                let length = Int(buffer.frameLength), seconds = Double(length) / buffer.format.sampleRate
                var sum: Float = 0
                var isVoiced = false
                if let samples = buffer.floatChannelData?[0] {
                    for i in 0..<length { sum += samples[i] * samples[i] }
                    isVoiced = voicing.add(UnsafeBufferPointer(start: samples, count: length))
                }
                let sound = voice.add(power: (sum / Float(max(1, length))).squareRoot(), seconds: seconds, isVoiced: isVoiced)
                latest.append(buffer)
                if latest.count > Int(NearVoice.notice / max(0.001, seconds)) { latest.removeFirst() }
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
        func swap(_ new: SpeechStream?, repeating: Bool = false) -> SpeechStream? {
            lock.withLock {
                if repeating { latest.forEach { new?.add($0) } }
                defer { stream = new }
                return stream
            }
        }
    }

    var onFailure: () -> Void = {}
    private var microphone: Microphone?
    private let feed = Feed()
    private var locale: Locale?
    private var timer: Timer?
    private var run = 0

    private var settled = ""
    private var changing = ""
    /// Pieces whose last words haven't arrived.
    private var unfinished = 0
    private var lastSound = Date.distantPast
    /// When the words last changed, and whether what came after them was sent on its way.
    private var lastWord = Date.distantPast, isFlushed = false
    private var soundSinceSwap = 0.0

    private var text: String { (settled + " " + changing).split(whereSeparator: \.isWhitespace).joined(separator: " ") }

    func start(locale: Locale) {
        stop()
        self.locale = locale
        run += 1
        reset()
        next()
        // A headset can take a moment until it's really there.
        let new = Microphone(onDevice: { [feed] in feed.use($0) }, onFailure: { [weak self] in
            guard let self, self.locale != nil else { return }
            onFailure()
        }) { [weak self] in self?.hear($0) }
        new.start()
        microphone = new
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.check() } }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        run += 1
        locale = nil
        timer?.invalidate()
        timer = nil
        feed.swap(nil)?.cancel()
        microphone?.stop()
        microphone = nil
        feed.rest()
    }

    /// Forgets what was heard so far, such as the reply coming out of the speakers.
    func discard() {
        run += 1
        reset()
        feed.swap(nil)?.cancel()
        next()
    }

    /// Only the last moment was the user.
    private func startOver() {
        run += 1
        reset()
        next(repeating: true)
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
    private func next(repeating: Bool = false) {
        guard let locale else { return }
        let stream = SpeechStream(locale: locale, words: words), current = run
        soundSinceSwap = 0
        if let old = feed.swap(stream, repeating: repeating) {
            old.finish()
            // Its last words take a tenth of a second. Now and then they never come, and the user would be left waiting.
            Task {
                try? await Task.sleep(for: .seconds(1.5))
                old.cancel()
            }
        }
        unfinished += 1
        Task { [weak self] in
            var open = ""
            do {
                for try await piece in stream.pieces {
                    guard let self, current == run else { return }
                    let before = LiveTalk.words(text)
                    open = piece.isFinal ? "" : piece.text
                    if piece.isFinal { settled += " " + piece.text; changing = "" } else { changing = piece.text }
                    // A full stop added to what was there isn't a new word.
                    if LiveTalk.words(text) != before { (lastWord, isFlushed) = (Date(), false) }
                    onText(text)
                }
            } catch {}
            guard let self, current == run else { return }
            unfinished -= 1
            // Cut off: what it had counts.
            if !open.isEmpty { settled += " " + open; if changing == open { changing = "" } }
        }
    }

    private func received(_ sound: NearVoice.Sound, level: Double, length: Double) {
        guard locale != nil else { return }
        if sound == .nearer { startOver() }
        if sound == .speaking || sound == .nearer {
            lastSound = Date()
            soundSinceSwap += length
        }
        onLevel(level)
    }

    private func check() {
        let pause = Date().timeIntervalSince(lastSound)
        // At the first short pause, have the recognizer settle its last words. That takes about a tenth of a second.
        if pause > 0.25, soundSinceSwap > 0.12 { next() }
        // Something goes on sounding, but no more words come of it: a television, or people further away. The user is done.
        let isDone = !text.isEmpty && Date().timeIntervalSince(lastWord) > LiveTalk.patience
        if isDone, !isFlushed, !changing.isEmpty { isFlushed = true; next() }
        guard unfinished <= 1, changing.isEmpty, !text.isEmpty, isDone || pause >= LiveTalk.pause(after: text) else { return }
        let said = text
        settled = ""
        onUtterance(said)
    }
}
