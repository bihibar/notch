import CoreML
import FluidAudio
import Foundation

// NotchCalls prepare <models>             downloads what's missing
// NotchCalls words <models> <recording>…  reads {"words": [names to expect], "language": "en"}, prints the words in each recording
// NotchCalls dictate <models>             gets ready and says []. Takes the sound as it's spoken, in lines of {"sound": 16-bit samples}, and answers
//                                         every line of {"from": second, "words", "language"} with the words from there on. {} begins another dictation.
// NotchCalls voices <models> <recording>  prints who spoke when

struct Request: Codable { var words: [String]?; var language: String?; var sound: Data?; var from: Double? }
struct Word: Codable { var text: String; var start: Double; var end: Double }
struct Turn: Codable { var speaker: String; var start: Double; var end: Double }

func fail(_ reason: String) -> Never {
    FileHandle.standardError.write(Data((reason + "\n").utf8))
    exit(1)
}

func reply(_ value: some Encodable) throws { FileHandle.standardOutput.write(try JSONEncoder().encode(value)) }

let arguments = CommandLine.arguments
guard arguments.count >= 3 else { fail("Not enough to go on.") }
let models = URL(fileURLWithPath: arguments[2], isDirectory: true)
let speech = models.appendingPathComponent("parakeet-redux", isDirectory: true), voices = models.appendingPathComponent("voices", isDirectory: true)
let recordings = arguments.dropFirst(3).map { URL(fileURLWithPath: $0) }
// After everything else, but not so far behind that the notes take minutes.
if arguments[1] != "prepare", arguments[1] != "dictate" { setpriority(PRIO_PROCESS, 0, 10) }

/// On the graphics chip, because for the Neural Engine the system would unpack this model into 1.1 GB on disk.
func speechModels() async throws -> AsrModels { try await AsrModels.downloadAndLoad(to: speech, version: .redux, encoderComputeUnits: .cpuAndGPU) }

/// The other way round for telling voices apart: the Neural Engine and small batches need a sixth of the memory.
func voiceManager() async throws -> OfflineDiarizerManager {
    var config = OfflineDiarizerConfig.default
    config.segmentation.batchSize = 4
    config.embedding.batchSize = 4
    config.postProcessing.exclusiveSegments = true
    let units = MLModelConfiguration()
    units.computeUnits = .cpuAndNeuralEngine
    let manager = OfflineDiarizerManager(config: config)
    try await manager.prepareModels(directory: voices, configuration: units)
    return manager
}

func words(in recording: URL, _ manager: AsrManager, language: String?) async throws -> [Word] {
    var state = TdtDecoderState.make(decoderLayers: await manager.decoderLayerCount)
    let heard = try await manager.transcribeDiskBacked(recording, decoderState: &state, language: language.flatMap(Language.init(rawValue:)))
    return buildWordTimings(from: heard.tokenTimings ?? []).map { Word(text: $0.word, start: $0.startTime, end: $0.endTime) }
}

do {
    switch arguments[1] {
    case "prepare":
        _ = try await speechModels()
        _ = try await voiceManager()
    case "words":
        let request = (try? JSONDecoder().decode(Request.self, from: FileHandle.standardInput.readDataToEndOfFile())) ?? Request()
        let manager = AsrManager(config: .init(parallelChunkConcurrency: 1))
        try await manager.loadModels(speechModels())
        await manager.setCustomVocabulary((request.words ?? []).map { CustomVocabularyTerm(text: $0) })
        var result: [[Word]] = []
        for recording in recordings {
            result.append(try await words(in: recording, manager, language: request.language))
        }
        try reply(result)
    case "dictate":
        // Listens from the first moment, so nothing said while the model loads is missed, and leaves when the app does.
        let (requests, incoming) = AsyncStream<Request>.makeStream()
        Thread.detachNewThread {
            while let line = readLine() {
                if let request = try? JSONDecoder().decode(Request.self, from: Data(line.utf8)) { incoming.yield(request) }
            }
            exit(0)
        }
        // Started when the user starts talking, so that it's ready by the time they stop. It never downloads: the models are there, or dictation wouldn't ask.
        let manager = AsrManager(config: .init(parallelChunkConcurrency: 1))
        try await manager.loadModels(AsrModels.loadLocal(from: speech, version: .redux, encoderComputeUnits: .cpuAndGPU))
        // The first time takes a second longer than any after it, so that one is spent on silence.
        var state = TdtDecoderState.make(decoderLayers: await manager.decoderLayerCount)
        _ = try? await manager.transcribe([Float](repeating: 0, count: 16000), decoderState: &state)
        func answer(_ words: [Word]) throws { FileHandle.standardOutput.write(try JSONEncoder().encode(words) + [0x0A]) }
        // An empty answer means it's ready.
        try answer([])
        // What hasn't been given up yet, and how many samples have.
        var sound: [Float] = [], gone = 0
        var known: [String]?
        // Past fifteen seconds it's read in windows, and those it has read before needn't be read again. That only holds while no names are given along.
        var windows = BatchWindowReuseContext(maximumEntries: 32)
        for await request in requests {
            if let more = request.sound {
                more.withUnsafeBytes { sound.append(contentsOf: $0.bindMemory(to: Int16.self).lazy.map { Float($0) / 32768 }) }
            } else if let from = request.from {
                if request.words != known {
                    await manager.setCustomVocabulary((request.words ?? []).map { CustomVocabularyTerm(text: $0) })
                    known = request.words
                }
                // The sentences before are settled, and their sound isn't needed any more.
                let first = min(max(Int(from * 16000) - gone, 0), sound.count)
                if first > 0 {
                    sound.removeFirst(first)
                    gone += first
                    windows = BatchWindowReuseContext(maximumEntries: 32)
                }
                // Less than a second is too little to go on.
                let part = sound + [Float](repeating: 0, count: max(0, 16000 - sound.count)), start = Double(gone) / 16000
                var state = TdtDecoderState.make(decoderLayers: await manager.decoderLayerCount)
                let heard = try? await manager.transcribe(part, decoderState: &state, language: request.language.flatMap(Language.init(rawValue:)), reuse: windows)
                try answer(buildWordTimings(from: heard?.tokenTimings ?? []).map { Word(text: $0.word, start: start + $0.startTime, end: start + $0.endTime) })
            } else {
                (sound, gone, windows) = ([], 0, BatchWindowReuseContext(maximumEntries: 32))
            }
        }
    case "voices":
        guard let recording = recordings.first else { fail("A recording is needed.") }
        try reply(try await voiceManager().process(recording).segments.map {
            Turn(speaker: $0.speakerId, start: Double($0.startTimeSeconds), end: Double($0.endTimeSeconds))
        })
    default: fail("Unknown request.")
    }
} catch { fail("\(error)") }
