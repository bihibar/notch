import Foundation
import NotchCore

/// A running Codex that answers questions with the user's ChatGPT account. Nothing is kept in Codex's history.
final class CodexProcess: AssistantProcess {
    private let process = Process(), input = Pipe(), output = Pipe()
    private let writer = DispatchQueue(label: "codex-input")
    private let thread: (_ model: String?) -> [String: Any]
    private let onEvent: (Assistant.Event) -> Void
    private var threadID: String?, turnID: String?
    private var waiting: (text: String, images: [Data])?
    /// Stopped before it was known what to stop.
    private var isInterrupted = false

    /// `onEvent` and `onExit` are called on the main queue.
    convenience init(executable: String, path: String, socket: String, memory: String, directory: URL,
                     onEvent: @escaping (Assistant.Event) -> Void, onExit: @escaping () -> Void) throws {
        try self.init(executable: executable, path: path, socket: socket, directory: directory,
                      thread: { CodexTalk.assistantThread(model: $0, memory: memory, directory: directory.path) }, onEvent: onEvent, onExit: onExit)
    }

    private init(executable: String, path: String, socket: String?, directory: URL, thread: @escaping (String?) -> [String: Any],
                 onEvent: @escaping (Assistant.Event) -> Void, onExit: @escaping () -> Void) throws {
        self.thread = thread
        self.onEvent = onEvent
        let settings = (try? String(contentsOfFile: NSHomeDirectory() + "/.codex/config.toml", encoding: .utf8)) ?? ""
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = CodexTalk.arguments(socket: socket, servers: CodexTalk.servers(in: settings))
        process.environment = ProcessInfo.processInfo.environment.merging(["PATH": path, Assistant.environmentKey: "1"]) { $1 }
        process.currentDirectoryURL = directory
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        var lines = LineBuffer()
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else {
                handle.readabilityHandler = nil
                DispatchQueue.main.async(execute: onExit)
                return
            }
            let news = lines.add(data).compactMap(CodexTalk.news(from:))
            if !news.isEmpty { DispatchQueue.main.async { news.forEach { self?.handle($0) } } }
        }
        try process.run()
        write(CodexTalk.line("initialize", id: CodexTalk.start, ["clientInfo": ["name": "notch", "title": "Notch", "version": "1"]]))
    }

    private func write(_ line: Data) { writer.async { [input] in try? input.fileHandleForWriting.write(contentsOf: line) } }

    private func handle(_ news: CodexTalk.News) {
        switch news {
        case .started:
            write(CodexTalk.line("initialized"))
            write(CodexTalk.line("model/list", id: CodexTalk.models))
        case .model(let model): write(CodexTalk.line("thread/start", id: CodexTalk.newThread, thread(model)))
        case .thread(let id):
            threadID = id
            if let waiting { self.waiting = nil; begin(waiting.text, waiting.images) }
        case .turn(let id):
            turnID = id
            if isInterrupted { interrupt() }
        case .event(let event):
            if case .finished = event { turnID = nil; isInterrupted = false }
            onEvent(event)
        case .asks(let id):
            write(((try? JSONSerialization.data(withJSONObject: ["id": id, "error": ["code": -32601, "message": "Not available here."]] as [String: Any])) ?? Data()) + [0x0A])
        case .failed(let id, let reason): if id != CodexTalk.interruption { waiting = nil; onEvent(.finished(error: reason)) }
        }
    }

    private func begin(_ text: String, _ images: [Data]) {
        guard let threadID else { waiting = (text, images); return }
        write(CodexTalk.line("turn/start", id: CodexTalk.newTurn, CodexTalk.turn(thread: threadID, text, images: images)))
    }

    func send(_ text: String, isDictated: Bool, isCall: Bool, images: [Data], screen: String, window: String) throws {
        guard process.isRunning else { throw CocoaError(.fileWriteUnknown) }
        begin(CodexTalk.words(text, isDictated: isDictated, isCall: isCall, screen: screen, window: window), images)
    }

    func interrupt() {
        if waiting != nil { waiting = nil; DispatchQueue.main.async { [onEvent] in onEvent(.finished(error: nil)) }; return }
        guard let threadID, let turnID else { isInterrupted = true; return }
        write(CodexTalk.line("turn/interrupt", id: CodexTalk.interruption, ["threadId": threadID, "turnId": turnID]))
    }

    func stop() {
        output.fileHandleForReading.readabilityHandler = nil
        if process.isRunning { process.terminate() }
    }

    /// One question, one answer, no tools. The process is gone afterwards.
    @MainActor
    static func ask(_ prompt: String, about text: String, directory: URL) async -> String? {
        guard let place = await Programs.find("codex") else { return nil }
        var codex: CodexProcess?, answer = "", isDone = false
        return await withCheckedContinuation { continuation in
            func end(_ result: String?) {
                guard !isDone else { return }
                isDone = true
                codex?.stop()
                codex = nil
                continuation.resume(returning: result)
            }
            codex = try? CodexProcess(executable: place.executable, path: place.path, socket: nil, directory: directory,
                                      thread: { CodexTalk.thread(model: $0, instructions: prompt, directory: directory.path) }, onEvent: { event in
                switch event {
                case .text(let new): answer += new
                case .finished(let error): end(error == nil && !answer.isEmpty ? answer.trimmingCharacters(in: .whitespacesAndNewlines) : nil)
                case .textStart, .tool: break
                }
            }, onExit: { end(nil) })
            guard codex != nil else { end(nil); return }
            codex?.begin(text, [])
            DispatchQueue.main.asyncAfter(deadline: .now() + 180) { end(nil) }
        }
    }
}
