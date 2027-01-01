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

// Opened inside the download, or where macOS runs it from a place that's gone later. What's set up from there would stop working.
// Before anything is saved, so the first time from Applications is still the first.
let isOnDownload = (try? Bundle.main.bundleURL.resourceValues(forKeys: [.volumeIsReadOnlyKey]))?.volumeIsReadOnly == true
if isOnDownload || Bundle.main.bundlePath.contains("/AppTranslocation/") {
    MainActor.assumeIsolated {
        app.setActivationPolicy(.regular)
        app.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Move Notch to Applications first"
        alert.informativeText = "Drag it onto the Applications folder, then open it from there."
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }
    exit(0)
}

let delegate = MainActor.assumeIsolated { AppDelegate() }
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
