import AppKit
import FoundationModels
import NotchCore

/// The program that turns recordings into words and voices, and its models. It only runs after a call.
enum CallHelper {
    static let models = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Notch/models", isDirectory: true)
    /// Written once everything has been downloaded.
    private static let mark = models.appendingPathComponent("ready")
    static let size = "231 MB"

    static var isReady: Bool { FileManager.default.fileExists(atPath: mark.path) && program != nil }
    static var program: String? {
        let path = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/NotchCalls").path
        return FileManager.default.isExecutableFile(atPath: path) ? path : nil
    }

    static func prepare() async -> Bool {
        guard let program else { return false }
        try? FileManager.default.createDirectory(at: models, withIntermediateDirectories: true)
        guard await Command.run(program, ["prepare", models.path], timeout: 3600, input: Data()).ok else { return false }
        return FileManager.default.createFile(atPath: mark.path, contents: nil)
    }

    private struct Request: Encodable { var words: [String]; var language: String? }

    static func words(in recordings: [URL], terms: [String], language: String?, timeout: Double) async -> [[CallHearing.Word]]? {
        guard let input = try? JSONEncoder().encode(Request(words: terms, language: language)) else { return nil }
        let words: [[CallHearing.Word]]? = await run("words", recordings, input: input, timeout: timeout)
        return words?.count == recordings.count ? words : nil
    }

    /// Started along with a dictation, sent its sound as it's spoken, and asked for the words at every pause.
    /// It stays for a minute after the last one: its model takes a second and a half to load, which a few words don't last, and 200 MB while it's there.
    final class Dictation: @unchecked Sendable {
        private let process = Process(), input = Pipe(), output = Pipe()
        private let lock = NSLock()
        /// Writing waits while the helper is busy, which the microphone's queue mustn't.
        private let writing = DispatchQueue(label: "dictation helper", qos: .userInitiated)
        private var received = Data()
        private var ready = false
        /// In the order they were asked. Nil once nobody waits for it any more.
        private var waiting: [CheckedContinuation<[CallHearing.Word]?, Never>?] = []
        private var asked = 0, answered = 0
        // Only on the main thread.
        private var leaving: DispatchWorkItem?
        private var until = Date.distantPast
        @MainActor private static var last: Dictation?

        /// The one that read the dictation before, if it's still there, or a new one.
        @MainActor static func start() -> Dictation? {
            if let last, last.process.isRunning {
                last.leaving?.cancel()
                last.send(Data("{}".utf8))
                return last
            }
            last = Dictation()
            return last
        }

        private init?() {
            guard CallHelper.isReady, let program else { return nil }
            process.executableURL = URL(fileURLWithPath: program)
            process.arguments = ["dictate", models.path]
            process.standardInput = input
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            guard (try? process.run()) != nil else { return nil }
            output.fileHandleForReading.readabilityHandler = { [weak self] handle in
                let data = handle.availableData
                guard let self, !data.isEmpty else { handle.readabilityHandler = nil; self?.giveUp(); return }
                receive(data)
            }
        }

        /// Its model is loaded.
        var isLoaded: Bool { lock.withLock { ready } }

        private func receive(_ data: Data) {
            var done: [(CheckedContinuation<[CallHearing.Word]?, Never>, [CallHearing.Word]?)] = []
            lock.withLock {
                received += data
                while let end = received.firstIndex(of: 0x0A) {
                    let line = Data(received[received.startIndex..<end])
                    received = Data(received[received.index(after: end)...])
                    guard ready else { ready = true; continue }
                    answered += 1
                    guard !waiting.isEmpty, let next = waiting.removeFirst() else { continue }
                    done.append((next, try? JSONDecoder().decode([CallHearing.Word].self, from: line)))
                }
            }
            done.forEach { $0.0.resume(returning: $0.1) }
        }

        private func giveUp() {
            let all = lock.withLock { defer { waiting = []; answered = asked }; return waiting }
            all.forEach { $0?.resume(returning: nil) }
        }

        private func send(_ line: Data) {
            writing.async { [self] in
                // Gone in the meantime.
                if (try? input.fileHandleForWriting.write(contentsOf: line + [0x0A])) == nil { giveUp() }
            }
        }

        /// More of what's being said, as 16-bit samples.
        func add(_ sound: Data) { send(Data(#"{"sound":""#.utf8) + sound.base64EncodedData() + Data(#""}"#.utf8)) }

        /// The words from that second on, with their times. Nil if it takes too long, and then it's not asked again.
        func words(from start: Double, terms: [String], language: String, timeout: Double) async -> [CallHearing.Word]? {
            struct Request: Encodable { var from: Double; var words: [String]; var language: String }
            guard process.isRunning, let line = try? JSONEncoder().encode(Request(from: start, words: terms, language: language)) else { return nil }
            return await withCheckedContinuation { done in
                let number = lock.withLock { waiting.append(done); asked += 1; return asked }
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { [weak self] in
                    guard let self else { return }
                    let late: CheckedContinuation<[CallHearing.Word]?, Never>? = self.lock.withLock {
                        let place = number - self.answered - 1
                        guard self.waiting.indices.contains(place) else { return nil }
                        defer { self.waiting[place] = nil }
                        return self.waiting[place]
                    }
                    guard let late else { return }
                    late.resume(returning: nil)
                    self.stop()
                }
                send(line)
            }
        }

        /// Done for now. Only one that has read a dictation is worth keeping: a tap on the key isn't.
        @MainActor func rest(didRead: Bool) {
            if didRead { until = Date().addingTimeInterval(60) }
            leaving?.cancel()
            let work = DispatchWorkItem { [weak self] in self?.stop() }
            leaving = work
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0, until.timeIntervalSinceNow), execute: work)
        }

        func stop() { if process.isRunning { process.terminate() } }
    }

    static func voices(in recording: URL, timeout: Double) async -> [CallHearing.Turn]? { await run("voices", [recording], input: Data(), timeout: timeout) }

    private static func run<Reply: Decodable>(_ request: String, _ recordings: [URL], input: Data, timeout: Double) async -> Reply? {
        guard isReady, let program else { return nil }
        let result = await Command.run(program, [request, models.path] + recordings.map(\.path), timeout: timeout, input: input)
        return result.ok ? try? JSONDecoder().decode(Reply.self, from: Data(result.output.utf8)) : nil
    }
}

/// From two recordings to a transcript with names.
@available(macOS 26.0, *)
enum CallReader {
    /// Parakeet's languages.
    static let languages: Set = ["bg", "cs", "da", "de", "el", "en", "es", "et", "fi", "fr", "hr", "hu", "it", "lt", "lv", "mt", "nl", "pl", "pt", "ro", "ru", "sk", "sl", "sv", "uk"]

    /// Apple's recognizer, seconds after the call: the user's words, then the others'.
    static func quickWords(mine: URL, theirs: URL, locale: Locale) async -> [[CallHearing.Word]] {
        async let own = try? SpeechStream.words(in: mine, locale: locale)
        async let others = try? SpeechStream.words(in: theirs, locale: locale)
        return [await own ?? [], await others ?? []]
    }

    static func lines(mine: URL, theirs: URL, quick: [[CallHearing.Word]], voices: Task<[CallHearing.Turn], Never>, start: Date, length: Double, names: SpeakerNames, terms: [String], locale: Locale) async -> [CallTranscript.Line] {
        let language = locale.language.languageCode?.identifier ?? "en", timeout = 300 + length
        let info = ProcessInfo.processInfo
        // Apple's own recognizer makes about twice the mistakes for a fraction of the work, so it's there for when the Mac has none to spare.
        let isStrained = info.isLowPowerModeEnabled || info.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue
        var words = quick
        if !isStrained, languages.contains(language),
           let better = await CallHelper.words(in: [mine, theirs], terms: terms, language: language, timeout: timeout) { words = better }
        let names = names.learned(theirs: words[1], mine: words[0])
        let turns = words[1].isEmpty ? [] : await voices.value
        return CallHearing(mine: words[0], theirs: words[1], turns: names.corrected(turns)).lines(start: start, names: names.names(for: turns))
    }

    /// The words in the transcript that are in the dictionary, so a name isn't suspected in them.
    @MainActor
    static func ordinary(_ lines: [CallTranscript.Line], language: String) async -> Set<String> {
        let checker = NSSpellChecker.shared
        var found: Set<String> = []
        for (index, word) in Set(lines.flatMap { $0.text.lowercased().split { !$0.isLetter && $0 != "'" && $0 != "’" }.map(String.init) }).enumerated() {
            if checker.checkSpelling(of: word, startingAt: 0, language: language, wrap: false, inSpellDocumentWithTag: 0, wordCount: nil).location == NSNotFound { found.insert(word) }
            // It only works on the main thread, and an hour has thousands of words. The panel gets its turn in between.
            if index % 20 == 19 { try? await Task.sleep(for: .milliseconds(1)) }
        }
        return found
    }

    /// The connected AI writes them, unless the transcript has to stay on this Mac or it can't be reached.
    static func notes(_ lines: [CallTranscript.Line], staysHere: Bool, directory: URL) async -> String? {
        if !staysHere {
            let claude = CallNotes(isSmall: false) { await AI.ask($0, about: $1, directory: directory) }
            if let notes = await claude.write(from: lines) { return notes }
        }
        guard SystemLanguageModel.default.isAvailable else { return nil }
        return await CallNotes(isSmall: true, ask: small).write(from: lines).map { $0 + "\n\n*Written on this Mac by a small model. Check it against the transcript.*" }
    }

    static func corrected(_ lines: [CallTranscript.Line], terms: [String], ordinary: Set<String>, staysHere: Bool, directory: URL) async -> [CallTranscript.Line] {
        let ask: CallNotes.Ask = { instructions, text in
            if !staysHere, let reply = await AI.ask(instructions, about: text, directory: directory) { return reply }
            return SystemLanguageModel.default.isAvailable ? await small(instructions, text) : nil
        }
        return await CallNotes(isSmall: false, ask: ask).corrected(lines, terms: terms, ordinary: ordinary)
    }

    /// Apple's model on this Mac. It runs in a system process.
    @Sendable private static func small(_ instructions: String, _ text: String) async -> String? {
        let session = LanguageModelSession(model: SystemLanguageModel(guardrails: .permissiveContentTransformations), instructions: instructions)
        return try? await session.respond(to: text, options: GenerationOptions(sampling: .greedy)).content
    }
}

/// Names and terms the user's projects are full of, which speech recognition doesn't know.
enum ProjectWords {
    /// The packages the projects use, those in the most projects first.
    static func packages(in folders: [String]) -> [String] {
        var counts: [String: Int] = [:]
        for folder in folders.prefix(12) {
            guard let data = FileManager.default.contents(atPath: folder + "/package.json"), data.count < 1_000_000,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            var names: Set<String> = []
            for key in ["dependencies", "devDependencies"] {
                for name in (json[key] as? [String: Any] ?? [:]).keys {
                    // "@supabase/supabase-js" is about Supabase.
                    let owner = name.hasPrefix("@") ? String(name.dropFirst().prefix { $0 != "/" }) : name
                    if owner.count >= 4, owner != "types", !owner.contains("-") { names.insert(owner) }
                }
            }
            for name in names { counts[name, default: 0] += 1 }
        }
        return counts.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(60).map { $0.key.prefix(1).uppercased() + $0.key.dropFirst() }
    }
}
