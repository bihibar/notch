import CoreML
import FluidAudio
import Foundation

// NotchCalls prepare <models>             downloads what's missing
// NotchCalls words <models> <recording>…  reads {"words": [names to expect], "language": "en"}, prints the words in each recording
// NotchCalls dictate <models>             gets ready, says [], then answers every line of {"words", "language", "recording"} with one of its own
// NotchCalls voices <models> <recording>  prints who spoke when

struct Request: Codable { var words: [String] = []; var language: String?; var recording: String? }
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
        await manager.setCustomVocabulary(request.words.map { CustomVocabularyTerm(text: $0) })
        var result: [[Word]] = []
        for recording in recordings {
            result.append(try await words(in: recording, manager, language: request.language))
        }
        try reply(result)
    case "dictate":
        // Started when the user starts talking, so that it's ready by the time they stop.
        let manager = AsrManager(config: .init(parallelChunkConcurrency: 1))
        try await manager.loadModels(speechModels())
        // The first time takes a second longer than any after it, so that one is spent on silence.
        var state = TdtDecoderState.make(decoderLayers: await manager.decoderLayerCount)
        _ = try? await manager.transcribe([Float](repeating: 0, count: 16000), decoderState: &state)
        func answer(_ words: [Word]) throws { FileHandle.standardOutput.write(try JSONEncoder().encode(words) + [0x0A]) }
        // An empty answer means it's ready.
        try answer([])
        var known: [String]?
        while let line = readLine(), let request = try? JSONDecoder().decode(Request.self, from: Data(line.utf8)), let recording = request.recording {
            if request.words != known {
                await manager.setCustomVocabulary(request.words.map { CustomVocabularyTerm(text: $0) })
                known = request.words
            }
            try answer((try? await words(in: URL(fileURLWithPath: recording), manager, language: request.language)) ?? [])
        }
    case "voices":
        guard let recording = recordings.first else { fail("A recording is needed.") }
        try reply(try await voiceManager().process(recording).segments.map {
            Turn(speaker: $0.speakerId, start: Double($0.startTimeSeconds), end: Double($0.endTimeSeconds))
        })
    default: fail("Unknown request.")
    }
} catch { fail("\(error)") }
