import AppKit
import NotchCore

// Claude Code runs this same binary as `Notch hook`, with the event on stdin.
// It must be quick, print nothing, and always succeed.
if CommandLine.arguments.dropFirst().first == "hook" {
    if let data = try? FileHandle.standardInput.readToEnd(), let event = HookEvent(json: data) {
        try? SessionStore().apply(event, pid: AgentProcess.current())
    }
    exit(0)
}

let app = NSApplication.shared
let delegate = MainActor.assumeIsolated { AppDelegate() }
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
