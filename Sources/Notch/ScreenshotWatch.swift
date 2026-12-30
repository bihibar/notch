import AppKit

/// Notices a screenshot being taken, so the panel can stay as it is while the pointer goes off to select an area.
/// Looks for what screenshot tools have in common: a window that suddenly covers the whole screen. No permission needed.
@MainActor
final class ScreenshotWatch {
    /// Covers that were there before, such as a dimming app's.
    private var usual: Set<Int> = []
    private var keysPressed = Date.distantPast

    private let queue = DispatchQueue(label: "screenshots", qos: .userInteractive)

    /// Call when the panel opens. The list of windows can take a tenth of a second on a busy Mac, so it's never waited for.
    func begin() {
        let sizes = NSScreen.screens.map(\.frame.size)
        queue.async {
            let found = Self.covers(sizes)
            DispatchQueue.main.async { MainActor.assumeIsolated { self.usual = found; self.isCovered = false } }
        }
    }

    /// ⌘⇧ starts nearly every screenshot shortcut, and the tool needs a moment to appear after it.
    func modifiersChanged() {
        if NSEvent.modifierFlags.isSuperset(of: [.command, .shift]) { keysPressed = Date() }
    }

    /// Something new covers the screen. Kept up to date while the panel is open, so closing it never has to wait for an answer.
    private var isCovered = false
    private var isLooking = false

    func refresh() {
        guard !isLooking else { return }
        isLooking = true
        let sizes = NSScreen.screens.map(\.frame.size)
        queue.async {
            let found = Self.covers(sizes)
            DispatchQueue.main.async { MainActor.assumeIsolated {
                self.isLooking = false
                self.isCovered = !found.subtracting(self.usual).isEmpty
            } }
        }
    }

    var isUnderway: Bool {
        modifiersChanged()
        return isCovered || Date().timeIntervalSince(keysPressed) < 1.5
    }

    nonisolated private static func covers(_ sizes: [CGSize]) -> Set<Int> {
        let own = Int(getpid())
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return Set(windows.compactMap { window in
            // Normal windows, full-screen ones included, are on layer 0.
            guard let layer = window[kCGWindowLayer as String] as? Int, layer > 0,
                  let id = window[kCGWindowNumber as String] as? Int, let pid = window[kCGWindowOwnerPID as String] as? Int, pid != own,
                  window[kCGWindowAlpha as String] as? Double ?? 1 > 0,
                  let bounds = window[kCGWindowBounds as String] as? NSDictionary, let frame = CGRect(dictionaryRepresentation: bounds),
                  sizes.contains(where: { frame.width >= $0.width && frame.height >= $0.height - 40 }) else { return nil }
            // Mission Control, the Notification Center and such.
            let bundle = NSRunningApplication(processIdentifier: pid_t(pid))?.bundleIdentifier
            guard let bundle, !["com.apple.dock", "com.apple.notificationcenterui", "com.apple.WindowManager", "com.apple.controlcenter"].contains(bundle) else { return nil }
            return id
        })
    }
}
