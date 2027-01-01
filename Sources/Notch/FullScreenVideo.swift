import AppKit
import IOKit.pwr_mgt
import NotchCore

/// Tells whether a video fills the screen: a full-screen space of the app that's playing, of a video player, or of one that keeps the
/// screen from going dark, which is what every video does, also in apps that don't tell macOS what they play. Other full-screen apps
/// don't count; the notch is as useful there as anywhere.
@MainActor
final class FullScreenVideo {
    private static let players: Set<String> = ["com.apple.QuickTimePlayerX", "com.apple.TV", "org.videolan.vlc", "com.colliderli.iina"]

    /// The app that's playing now, if any.
    var playing: () -> String? = { nil }
    /// A call keeps the screen on as well, and there the notch shows that it's being written down.
    var isOnCall: () -> Bool = { false }
    var onChange: (_ isShown: Bool) -> Void = { _ in }
    /// Stays so while the video is paused, until the user leaves its space.
    private(set) var isShown = false
    /// The one the notch is on.
    var screen: CGDirectDisplayID = 0 { didSet { if screen != oldValue { check() } } }
    /// The app it was. Another full-screen app beside it starts afresh.
    private var player: String?
    private var observers: [NSObjectProtocol] = []
    private var timer: Timer?

    func start() {
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification] {
            observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.check() }
            })
        }
        check()
    }

    /// Also when something starts to play.
    func check() {
        let front = NSWorkspace.shared.frontmostApplication, app = front?.bundleIdentifier, isFull = isFullScreen()
        let goesOn = isShown && app == player
        let isVideo = isFull && !goesOn && (app.map { Self.players.contains($0) || $0 == playing() } ?? false
            || !isOnCall() && !(app.map(CallApp.isOnlyForCalls) ?? false) && front.map { Self.keepsScreenOn($0.processIdentifier) } ?? false)
        let new = isFull && (isVideo || goesOn)
        player = new ? app : nil
        // It may only begin once it's full screen, and nothing tells when. Anywhere else there's nothing to look for.
        watch(isFull && !new)
        guard new != isShown else { return }
        isShown = new
        onChange(new)
    }

    private func watch(_ isOn: Bool) {
        guard isOn != (timer != nil) else { return }
        timer?.invalidate()
        timer = nil
        guard isOn else { return }
        let new = Timer(timeInterval: 2, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.check() } }
        new.tolerance = 0.5
        RunLoop.main.add(new, forMode: .common)
        timer = new
    }

    private static func keepsScreenOn(_ app: pid_t) -> Bool {
        var found: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&found) == kIOReturnSuccess, let all = found?.takeRetainedValue() as? [NSNumber: [[String: Any]]] else { return false }
        return all[NSNumber(value: app)]?.contains {
            ["PreventUserIdleDisplaySleep", "NoDisplaySleepAssertion"].contains($0["AssertType"] as? String ?? "") && $0["AssertLevel"] as? Int != 0
        } ?? false
    }

    private static let spaces: (connect: @convention(c) () -> Int32, copy: @convention(c) (Int32) -> Unmanaged<CFArray>?)? = {
        guard let library = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY),
              let connect = dlsym(library, "SLSMainConnectionID"), let copy = dlsym(library, "SLSCopyManagedDisplaySpaces") else { return nil }
        return (unsafeBitCast(connect, to: (@convention(c) () -> Int32).self), unsafeBitCast(copy, to: (@convention(c) (Int32) -> Unmanaged<CFArray>?).self))
    }()

    private func isFullScreen() -> Bool {
        guard let spaces = Self.spaces, let displays = spaces.copy(spaces.connect())?.takeRetainedValue() as? [[String: Any]] else { return false }
        let id = CGDisplayCreateUUIDFromDisplayID(screen).map { CFUUIDCreateString(nil, $0.takeRetainedValue()) as String }
        let display = displays.first { $0["Display Identifier"] as? String == id } ?? displays.first
        return (display?["Current Space"] as? [String: Any])?["type"] as? Int == 4
    }
}
