import AppKit
import NotchCore

// Claude Code runs this same binary as `Notch hook`, with the event on stdin.
// It must be quick, print nothing, and always succeed.
if CommandLine.arguments.dropFirst().first == "hook" {
    if ProcessInfo.processInfo.environment[Assistant.environmentKey] != nil { exit(0) }
    if let data = try? FileHandle.standardInput.readToEnd(), let event = HookEvent(json: data) {
        try? SessionStore().apply(event, pid: AgentProcess.current())
    }
    exit(0)
}

// Notch itself runs this, to have a map drawn.
if CommandLine.arguments.dropFirst().first == MapOrder.argument { MainActor.assumeIsolated { MapOrder.serve() } }

// Writing to a Claude process that has quit should be an error to handle, not the end of the app.
signal(SIGPIPE, SIG_IGN)

let app = NSApplication.shared
let delegate = MainActor.assumeIsolated { AppDelegate() }
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
