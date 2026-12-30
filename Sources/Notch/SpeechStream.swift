import AVFoundation
import CoreMedia
import Speech

/// Live transcription with the speech model built into macOS 26. Everything stays on the Mac.
/// The model runs in a system process and only while a stream is open.
@available(macOS 26.0, *)
final class SpeechStream: @unchecked Sendable {
    struct Piece: Sendable {
        var text: String
        /// Won't change any more.
        var isFinal: Bool
        /// Seconds since the first audio.
        var start: Double
        var end: Double
    }

    let pieces: AsyncThrowingStream<Piece, Error>
    private let output: AsyncThrowingStream<Piece, Error>.Continuation
    private let audio: AsyncStream<AVAudioPCMBuffer>.Continuation
    private var work: Task<Void, Never>?

    /// `isLive` also reports text that may still change. It costs more energy, so calls leave it off.
    init(locale: Locale, isLive: Bool, words: [String] = []) {
        (pieces, output) = AsyncThrowingStream.makeStream()
        let (buffers, audio) = AsyncStream<AVAudioPCMBuffer>.makeStream()
        self.audio = audio
        let output = output
        work = Task.detached(priority: isLive ? .userInitiated : .utility) {
            do {
                let module = SpeechTranscriber(locale: locale, transcriptionOptions: [],
                                               reportingOptions: isLive ? [.volatileResults, .fastResults] : [], attributeOptions: [])
                let analyzer = SpeechAnalyzer(modules: [module], options: .init(priority: isLive ? .userInitiated : .utility,
                                                                                modelRetention: .whileInUse))
                guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module]) else {
                    throw Listener.Failure.unavailable
                }
                if !words.isEmpty {
                    let context = AnalysisContext()
                    context.contextualStrings[.general] = words
                    try await analyzer.setContext(context)
                }
                let results = Task {
                    for try await result in module.results {
                        output.yield(Piece(text: String(result.text.characters), isFinal: result.isFinal,
                                           start: result.range.start.seconds, end: result.range.end.seconds))
                    }
                }
                let converter = Converter(to: format)
                try await withTaskCancellationHandler {
                    // Returns when the audio ends; finishing then delivers the last words.
                    let end = try await analyzer.analyzeSequence(buffers.compactMap { buffer in
                        converter.convert(buffer).map { AnalyzerInput(buffer: $0) }
                    })
                    if let end { try await analyzer.finalizeAndFinish(through: end) } else { await analyzer.cancelAndFinishNow() }
                    try await results.value
                } onCancel: {
                    results.cancel()
                    Task { await analyzer.cancelAndFinishNow() }
                }
                output.finish()
            } catch {
                output.finish(throwing: error)
            }
        }
    }

    /// The buffer must not be reused by the caller.
    func add(_ buffer: AVAudioPCMBuffer) { audio.yield(buffer) }

    /// No more audio. `pieces` ends after the last words.
    func finish() { audio.finish() }

    func cancel() {
        audio.finish()
        work?.cancel()
        output.finish()
    }

    /// The language to listen in, once its model is on this Mac. Otherwise starts Apple's download and gives nil for now.
    static func readyLocale() async -> Locale? {
        guard SpeechTranscriber.isAvailable else { return nil }
        var locale = await SpeechTranscriber.supportedLocale(equivalentTo: .current)
        if locale == nil { locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: "en_US")) }
        guard let locale else { return nil }
        let module = SpeechTranscriber(locale: locale, preset: .transcription)
        if await AssetInventory.status(forModules: [module]) == .installed { return locale }
        try? await AssetInventory.assetInstallationRequest(supporting: [module])?.downloadAndInstall()
        return await AssetInventory.status(forModules: [module]) == .installed ? locale : nil
    }
}

/// Resamples to one format, whatever comes in. Used from one task.
private final class Converter: @unchecked Sendable {
    private let format: AVAudioFormat
    private var converter: AVAudioConverter?

    init(to format: AVAudioFormat) { self.format = format }

    func convert(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        if buffer.format == format { return buffer }
        if converter?.inputFormat != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: format)
            converter?.primeMethod = .none
        }
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * format.sampleRate / buffer.format.sampleRate).rounded(.up)) + 16
        guard let converter, let result = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return nil }
        var isUsed = false
        var error: NSError?
        converter.convert(to: result, error: &error) { _, status in
            status.pointee = isUsed ? .noDataNow : .haveData
            defer { isUsed = true }
            return isUsed ? nil : buffer
        }
        return error == nil && result.frameLength > 0 ? result : nil
    }
}
