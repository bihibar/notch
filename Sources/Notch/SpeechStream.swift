import AVFoundation
import CoreMedia
import NotchCore
import os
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
        /// Only for calls, once it's final.
        var words: [CallHearing.Word] = []
    }

    let pieces: AsyncThrowingStream<Piece, Error>
    private let output: AsyncThrowingStream<Piece, Error>.Continuation
    private let audio: AsyncStream<AVAudioPCMBuffer>.Continuation
    private var work: Task<Void, Never>?

    /// Also reports text that may still change. A call isn't in a hurry, and needs to know when each word was said.
    init(locale: Locale, words: [String] = [], isCall: Bool = false) {
        (pieces, output) = AsyncThrowingStream.makeStream()
        let (buffers, audio) = AsyncStream<AVAudioPCMBuffer>.makeStream()
        self.audio = audio
        let output = output
        work = Task.detached(priority: isCall ? .utility : .userInitiated) {
            do {
                let module = SpeechTranscriber(locale: locale, transcriptionOptions: [],
                                               reportingOptions: [.volatileResults, .fastResults], attributeOptions: isCall ? [.audioTimeRange] : [])
                let analyzer = SpeechAnalyzer(modules: [module], options: .init(priority: isCall ? .utility : .userInitiated,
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
                                           start: result.range.start.seconds, end: result.range.end.seconds,
                                           words: isCall && result.isFinal ? Self.words(result.text) : []))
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

    private static func words(_ text: AttributedString) -> [CallHearing.Word] {
        text.runs.compactMap { run in
            let word = String(text[run.range].characters).trimmingCharacters(in: .whitespacesAndNewlines)
            return word.isEmpty ? nil : run.audioTimeRange.map { .init(word, $0.start.seconds, $0.end.seconds) }
        }
    }

    /// The words of a recording, with their times.
    static func words(in recording: URL, locale: Locale) async throws -> [CallHearing.Word] {
        let module = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [], attributeOptions: [.audioTimeRange])
        let analyzer = SpeechAnalyzer(modules: [module], options: .init(priority: .utility, modelRetention: .whileInUse))
        let file = try AVAudioFile(forReading: recording)
        guard file.length > 0 else { return [] }
        async let words = module.results.reduce(into: [CallHearing.Word]()) { words, result in
            words += Self.words(result.text)
        }
        if let end = try await analyzer.analyzeSequence(from: file) { try await analyzer.finalizeAndFinish(through: end) } else { await analyzer.cancelAndFinishNow() }
        return try await words
    }

    /// The language to listen in, once its model is on this Mac. Otherwise starts Apple's download and gives nil for now.
    static func readyLocale() async -> Locale? {
        if let known = known.withLock({ $0 }) { return known }
        // One for everyone who asks, and nobody who stops waiting stops the download.
        let search = search.withLock { running in
            if let running { return running }
            let new = Task { await findLocale() }
            running = new
            return new
        }
        let locale = await search.value
        known.withLock { $0 = locale }
        // Didn't work, so the next one tries again.
        if locale == nil { self.search.withLock { if $0 == search { $0 = nil } } }
        return locale
    }

    static var isReady: Bool { known.withLock { $0 != nil } }
    private static let search = OSAllocatedUnfairLock<Task<Locale?, Never>?>(initialState: nil)

    /// Asking the system takes a moment, which a call that has begun doesn't have.
    private static let known = OSAllocatedUnfairLock<Locale?>(initialState: nil)

    private static func findLocale() async -> Locale? {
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
final class Converter: @unchecked Sendable {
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
