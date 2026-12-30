import Foundation
import NotchCore

/// A running Claude Code that answers questions. Kept alive between questions so follow-ups are quick.
final class ClaudeProcess {
    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()

    /// `onEvent` and `onExit` are called on the main queue.
    init(executable: String, path: String, socket: String, directory: URL,
         onEvent: @escaping (Assistant.Event) -> Void, onExit: @escaping () -> Void) throws {
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = path
        environment[Assistant.environmentKey] = "1"
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = try Assistant.arguments(socket: socket)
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

    func send(_ text: String) throws {
        try input.fileHandleForWriting.write(contentsOf: Assistant.message(text))
    }

    func stop() {
        output.fileHandleForReading.readabilityHandler = nil
        if process.isRunning { process.terminate() }
    }

    /// Finds `claude` the way the user's terminal would; apps opened from Finder don't get that PATH.
    static func locate() async -> (executable: String, path: String)? {
        let home = NSHomeDirectory()
        let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        let mark = "notch-path:"
        let result = await Command.run(shell, ["-lic", "echo; echo \"\(mark)$PATH\""], timeout: 8)
        let found = result.output.split(separator: "\n").last { $0.hasPrefix(mark) }?.dropFirst(mark.count)
        let usual = ["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"]
        let folders = (found?.split(separator: ":").map(String.init) ?? []) + usual
        let candidates = folders.map { $0 + "/claude" } + ["\(home)/.claude/local/claude"]
        return candidates.first(where: FileManager.default.isExecutableFile(atPath:))
            .map { ($0, folders.joined(separator: ":")) }
    }
}

enum Command {
    /// Runs a program and collects what it prints. Arguments are passed as they are, never through a shell.
    static func run(_ path: String, _ arguments: [String], timeout: TimeInterval = 30) async -> (ok: Bool, output: String) {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process(), pipe = Pipe()
                process.executableURL = URL(fileURLWithPath: path)
                process.arguments = arguments
                process.standardInput = FileHandle.nullDevice
                process.standardOutput = pipe
                process.standardError = pipe
                do { try process.run() } catch {
                    continuation.resume(returning: (false, error.localizedDescription))
                    return
                }
                let limit = DispatchWorkItem { process.terminate() }
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: limit)
                let data = (try? pipe.fileHandleForReading.readToEnd()) ?? Data()
                process.waitUntilExit()
                limit.cancel()
                let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                continuation.resume(returning: (process.terminationStatus == 0, text))
            }
        }
    }
}
