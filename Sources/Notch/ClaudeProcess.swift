import Foundation
import NotchCore
import os

/// What answers questions. Kept alive between them.
protocol AssistantProcess: AnyObject {
    func send(_ text: String, isDictated: Bool, isCall: Bool, images: [Data], screen: String, window: String) throws
    func interrupt()
    func stop()
}

/// A running Claude Code that answers questions. Kept alive between questions so follow-ups are quick.
final class ClaudeProcess: AssistantProcess {
    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private let writer = DispatchQueue(label: "claude-input")

    /// `onEvent` and `onExit` are called on the main queue.
    init(executable: String, path: String, socket: String, memory: String, directory: URL,
         onEvent: @escaping (Assistant.Event) -> Void, onExit: @escaping () -> Void) throws {
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = path
        environment[Assistant.environmentKey] = "1"
        // Answers sooner, and these requests don't need it.
        environment["MAX_THINKING_TOKENS"] = "0"
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = try Assistant.arguments(socket: socket, memory: memory)
        process.environment = environment
        process.currentDirectoryURL = directory
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice

        var lines = LineBuffer()
        output.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            guard !data.isEmpty else {
                handle.readabilityHandler = nil
                DispatchQueue.main.async(execute: onExit)
                return
            }
            let events = lines.add(data).compactMap(Assistant.event(from:))
            if !events.isEmpty { DispatchQueue.main.async { events.forEach(onEvent) } }
        }
        try process.run()
    }

    func interrupt() {
        guard process.isRunning, let line = try? Assistant.interruption(id: UUID().uuidString) else { return }
        writer.async { [input] in try? input.fileHandleForWriting.write(contentsOf: line) }
    }

    func send(_ text: String, isDictated: Bool, isCall: Bool, images: [Data], screen: String, window: String) throws {
        guard process.isRunning else { throw CocoaError(.fileWriteUnknown) }
        let message = try Assistant.message(text, isDictated: isDictated, isCall: isCall, images: images, screen: screen, window: window)
        // Pictures don't fit the pipe at once, and waiting for Claude to read them would freeze the panel.
        writer.async { [input] in try? input.fileHandleForWriting.write(contentsOf: message) }
    }

    func stop() {
        output.fileHandleForReading.readabilityHandler = nil
        if process.isRunning { process.terminate() }
    }

    /// One question, one answer, no tools. The process is gone afterwards.
    static func ask(_ prompt: String, about text: String, directory: URL) async -> String? {
        guard let location = await Programs.find("claude") else { return nil }
        let result = await Command.run(location.executable, [
            "-p", "--model", "haiku", "--tools", "", "--strict-mcp-config", "--setting-sources", "",
            "--disable-slash-commands", "--no-session-persistence", "--system-prompt", prompt,
        ], timeout: 180, input: Data(text.utf8), environment: ["PATH": location.path, Assistant.environmentKey: "1", "MAX_THINKING_TOKENS": "0"], directory: directory)
        return result.ok && !result.output.isEmpty ? result.output : nil
    }
}

enum Programs {
    /// Finds a program the way the user's terminal would; apps opened from Finder don't get that PATH.
    static func find(_ name: String) async -> (executable: String, path: String)? {
        if let known = known.withLock({ $0[name] }), FileManager.default.isExecutableFile(atPath: known.executable) { return known }
        let home = NSHomeDirectory()
        let folders = await terminalFolders() + ["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"]
        // Codex also comes inside its own app.
        let extra = name == "claude" ? ["\(home)/.claude/local/claude"] : ["/Applications/Codex.app/Contents/Resources/codex"]
        guard let program = (folders.map { $0 + "/" + name } + extra).first(where: FileManager.default.isExecutableFile(atPath:)) else { return nil }
        let place = (executable: program, path: folders.joined(separator: ":"))
        known.withLock { $0[name] = place }
        return place
    }

    /// Asking takes a whole shell with everything the user has it do first, so everyone who wants to know within half a minute shares an answer.
    private static func terminalFolders() async -> [String] {
        let asked = shell.withLock { last in
            if let last, Date().timeIntervalSince(last.at) < 30 { return last.answer }
            let answer = Task {
                let mark = "notch-path:"
                let result = await Command.run(ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh", ["-lic", "echo; echo \"\(mark)$PATH\""], timeout: 8)
                return result.output.split(separator: "\n").last { $0.hasPrefix(mark) }?.dropFirst(mark.count).split(separator: ":").map(String.init) ?? []
            }
            last = (answer, Date())
            return answer
        }
        return await asked.value
    }

    private static let shell = OSAllocatedUnfairLock<(answer: Task<[String], Never>, at: Date)?>(initialState: nil)
    private static let known = OSAllocatedUnfairLock<[String: (executable: String, path: String)]>(initialState: [:])
}

enum Command {
    /// Runs a program and collects what it prints. Arguments are passed as they are, never through a shell.
    static func run(_ path: String, _ arguments: [String], timeout: TimeInterval = 30, input: Data? = nil,
                    environment: [String: String] = [:], directory: URL? = nil) async -> (ok: Bool, output: String) {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process(), pipe = Pipe()
                process.executableURL = URL(fileURLWithPath: path)
                process.arguments = arguments
                let source = input.map { _ in Pipe() }
                process.standardInput = source ?? FileHandle.nullDevice
                process.standardOutput = pipe
                process.standardError = input == nil ? pipe : FileHandle.nullDevice
                if !environment.isEmpty { process.environment = ProcessInfo.processInfo.environment.merging(environment) { $1 } }
                process.currentDirectoryURL = directory
                let printed = OSAllocatedUnfairLock(initialState: Data()), ended = DispatchSemaphore(value: 0)
                pipe.fileHandleForReading.readabilityHandler = { handle in
                    let data = handle.availableData
                    if data.isEmpty { handle.readabilityHandler = nil; ended.signal() } else { printed.withLock { $0 += data } }
                }
                do { try process.run() } catch {
                    pipe.fileHandleForReading.readabilityHandler = nil
                    continuation.resume(returning: (false, error.localizedDescription))
                    return
                }
                if let input, let source {
                    // On its own queue: both sides could otherwise wait for each other.
                    DispatchQueue.global().async {
                        try? source.fileHandleForWriting.write(contentsOf: input)
                        try? source.fileHandleForWriting.close()
                    }
                }
                let limit = DispatchWorkItem {
                    process.terminate()
                    // Not everything stops when it's asked to.
                    DispatchQueue.global().asyncAfter(deadline: .now() + 2) { if process.isRunning { kill(process.processIdentifier, SIGKILL) } }
                }
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: limit)
                process.waitUntilExit()
                limit.cancel()
                // Something it started can go on in the background and hold on to its output for good.
                _ = ended.wait(timeout: .now() + 1)
                pipe.fileHandleForReading.readabilityHandler = nil
                let text = String(decoding: printed.withLock { $0 }, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                continuation.resume(returning: (process.terminationStatus == 0, text))
            }
        }
    }
}
