import AppKit
import NotchCore

extension Memory {
    /// What's remembered and the notes, as files.
    @MainActor func showInFinder() {
        let files = [directory.appendingPathComponent("memory.md"), directory.appendingPathComponent("notes")].filter { FileManager.default.fileExists(atPath: $0.path) }
        if files.isEmpty { NSWorkspace.shared.open(directory) } else { NSWorkspace.shared.activateFileViewerSelecting(files) }
    }
}
