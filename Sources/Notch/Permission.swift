import AppKit
import CoreLocation

/// Permissions that can only be given in System Settings.
enum Permission: Equatable {
    case accessibility, screen, location

    var isGranted: Bool {
        switch self {
        case .accessibility: return AXIsProcessTrusted()
        case .screen: return CGPreflightScreenCaptureAccess()
        case .location: return [.authorizedAlways, .authorized].contains(CLLocationManager().authorizationStatus)
        }
    }

    var name: String {
        switch self {
        case .accessibility: return "Accessibility"
        case .screen: return "Screen & System Audio Recording"
        case .location: return "Location Services"
        }
    }

    var reason: String {
        switch self {
        case .accessibility: return "To use other apps, turn on Notch under Accessibility."
        case .screen: return "To see the screen, turn on Notch under Screen & System Audio Recording. macOS may ask to reopen Notch."
        case .location: return "To know where you are, turn on Notch under Location Services."
        }
    }

    /// What the assistant is told.
    var missing: String {
        "Notch needs the \(name) permission first. An Open Settings button for it is shown below your reply. Tell the user to press it, turn on Notch, and ask again."
    }

    /// Opens the right page. The first time, macOS also has to be asked, which is what puts Notch in the list.
    @MainActor func openSettings() {
        let key = "askedFor.\(name)"
        if !UserDefaults.standard.bool(forKey: key) {
            UserDefaults.standard.set(true, forKey: key)
            switch self {
            case .accessibility: _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
            case .screen: _ = CGRequestScreenCaptureAccess()
            // It was asked when the question came up.
            case .location: break
            }
        }
        Self.open(self == .accessibility ? "Privacy_Accessibility" : self == .screen ? "Privacy_ScreenCapture" : "Privacy_LocationServices")
    }

    /// A page of Privacy & Security.
    static func open(_ page: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(page)") { NSWorkspace.shared.open(url) }
    }
}

/// macOS shows its permission prompts below the notch panel's level, so the panel steps behind them.
@MainActor
enum SystemPrompt {
    static weak var panel: NSPanel?
    private static var waiting = 0
    private static var level: NSWindow.Level?

    /// Runs something that may bring up a prompt. Answers that arrive within `delay` didn't need one, and nothing moves.
    static func allowing<T>(after delay: Double = 0.2, _ work: () async throws -> T) async rethrows -> T {
        waiting += 1
        let lowering = Task {
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, level == nil, let panel else { return }
            level = panel.level
            panel.level = .normal
        }
        defer {
            lowering.cancel()
            waiting -= 1
            if waiting == 0, let old = level {
                panel?.level = old
                level = nil
            }
        }
        return try await work()
    }
}
