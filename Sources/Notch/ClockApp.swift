import AppKit
import NotchCore

/// Timers and alarms in macOS's own Clock. Only Shortcuts may add them there, so Notch brings two small shortcuts, which the user
/// adds once. They run without a window.
enum ClockApp {
    enum Shortcut: String, CaseIterable {
        case timer = "Notch Timer", alarm = "Notch Alarm"

        var file: URL? { Bundle.main.url(forResource: rawValue, withExtension: "shortcut") }
    }

    private static let queue = DispatchQueue(label: "clock", qos: .userInitiated)

    /// Running one that's missing would hang, so this is asked every time. It takes about 15 ms.
    static func added() async -> Set<Shortcut> {
        let names = (try? await run(["list"], waiting: 5)) ?? ""
        return Set(names.split(separator: "\n").compactMap { Shortcut(rawValue: String($0)) })
    }

    static func startTimer(seconds: Int) async throws { try await run(.timer, "\(seconds)") }

    static func addAlarm(hour: Int, minute: Int, label: String) async throws {
        try await run(.alarm, String(format: "%02d:%02d", hour, minute) + "\n" + label.replacingOccurrences(of: "\n", with: " "))
    }

    /// Shows the ones that are still missing in Shortcuts, where the user adds them.
    @MainActor static func offer() {
        Task {
            let known = await added()
            for shortcut in Shortcut.allCases where !known.contains(shortcut) {
                if let file = shortcut.file { NSWorkspace.shared.open(file) }
            }
        }
    }

    private static func run(_ shortcut: Shortcut, _ text: String) async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".txt")
        try text.write(to: file, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: file) }
        // The first time, macOS may ask whether the shortcut is allowed to.
        _ = try await run(["run", shortcut.rawValue, "--input-path", file.path], waiting: 30)
    }

    private static func run(_ arguments: [String], waiting limit: Double) async throws -> String {
        try await withCheckedThrowingContinuation { result in
            queue.async {
                result.resume(with: Result {
                    let process = Process(), output = Pipe(), done = DispatchSemaphore(value: 0)
                    process.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
                    process.arguments = arguments
                    process.standardInput = FileHandle.nullDevice
                    process.standardOutput = output
                    process.standardError = output
                    process.terminationHandler = { _ in done.signal() }
                    try process.run()
                    DispatchQueue.global().asyncAfter(deadline: .now() + limit) { if process.isRunning { process.terminate() } }
                    let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                    done.wait()
                    // Not tried another way: it may have been set all the same, and two would ring.
                    guard process.terminationReason == .exit else { throw ToolError("Clock didn't answer. Look there before trying again.") }
                    guard process.terminationStatus == 0 else { throw ToolError("Clock couldn't do it. \(text.prefix(200))") }
                    return text
                })
            }
        }
    }
}
