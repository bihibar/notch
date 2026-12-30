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

    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var silence: Timer?
    private var heard = false

    static func requestAccess() async -> Bool {
        let speech = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0 == .authorized) }
        }
        guard speech else { return false }
        return await AVCaptureDevice.requestAccess(for: .audio)
    }

    /// Call on the main queue.
    func start() throws {
        stop()
        guard let recognizer = SFSpeechRecognizer() ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US")),
              recognizer.isAvailable else { throw Failure.unavailable }
        let microphone = engine.inputNode
        let format = microphone.outputFormat(forBus: 0)
        guard format.channelCount > 0, format.sampleRate > 0 else { throw Failure.unavailable }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        // Keeps audio on the Mac whenever the language supports it.
        request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
        self.request = request
        heard = false

        microphone.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            request.append(buffer)
            let level = Self.level(buffer)
            DispatchQueue.main.async { if self?.request === request { self?.onLevel(level) } }
        }
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString ?? ""
            let isFinal = result?.isFinal ?? false
            DispatchQueue.main.async {
                guard let self, self.request === request else { return }
                if !text.isEmpty {
                    self.heard = true
                    self.onText(text)
                }
                if isFinal || error != nil { self.finish() } else if !text.isEmpty { self.waitForSilence(1.4) }
            }
        }
        engine.prepare()
        do { try engine.start() } catch {
            stop()
            throw Failure.unavailable
        }
        waitForSilence(8)
    }

    func stop() {
        silence?.invalidate()
        silence = nil
        guard request != nil else { return }
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        request = nil
        task?.cancel()
        task = nil
    }

    private func finish() {
        let heard = heard
        stop()
        onEnd(heard)
    }

    private func waitForSilence(_ seconds: TimeInterval) {
        silence?.invalidate()
        let timer = Timer(timeInterval: seconds, repeats: false) { [weak self] _ in self?.finish() }
        RunLoop.main.add(timer, forMode: .common)
        silence = timer
    }

    /// Loudness from 0 to 1.
    private static func level(_ buffer: AVAudioPCMBuffer) -> Double {
        guard let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return 0 }
        var sum: Float = 0
        for i in 0..<Int(buffer.frameLength) { sum += samples[i] * samples[i] }
        let decibels = 10 * log10(max(sum / Float(buffer.frameLength), 1e-10))
        return Double(min(1, max(0, (decibels + 55) / 40)))
    }
}

/// Reads replies aloud, sentence by sentence as they arrive.
final class Speaker {
    private let synthesizer = AVSpeechSynthesizer()
    private var chunker = SentenceChunker()

    func add(_ text: String) { chunker.add(text).forEach(speak) }
    func finish() { chunker.finish().map(speak) }
    func stop() {
        chunker = SentenceChunker()
        synthesizer.stopSpeaking(at: .immediate)
    }

    private func speak(_ sentence: String) {
        let utterance = AVSpeechUtterance(string: sentence)
        // The voice chosen in System Settings > Accessibility > Spoken Content.
        utterance.prefersAssistiveTechnologySettings = true
        synthesizer.speak(utterance)
    }
}
