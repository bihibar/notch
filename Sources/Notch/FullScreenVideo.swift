import AppKit

/// Tells whether a video fills the screen: a full-screen space of the app that's playing, or of a video player. Other full-screen apps
/// don't count; the notch is as useful there as anywhere.
@MainActor
final class FullScreenVideo {
    private static let players: Set<String> = ["com.apple.QuickTimePlayerX", "com.apple.TV", "org.videolan.vlc", "com.colliderli.iina"]

    /// The app that's playing now, if any.
    var playing: () -> String? = { nil }
    var onChange: (_ isShown: Bool) -> Void = { _ in }
    /// Stays so while the video is paused, until the user leaves its space.
    private(set) var isShown = false
    private var observers: [NSObjectProtocol] = []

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
        let app = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        let isVideo = app.map { Self.players.contains($0) || $0 == playing() } ?? false
        // Asks for the space only when it can matter.
        let new = (isVideo || isShown) && Self.isFullScreen()
        guard new != isShown else { return }
        isShown = new
        onChange(new)
    }

    private static let spaces: (connect: @convention(c) () -> Int32, copy: @convention(c) (Int32) -> Unmanaged<CFArray>?)? = {
        guard let library = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY),
              let connect = dlsym(library, "SLSMainConnectionID"), let copy = dlsym(library, "SLSCopyManagedDisplaySpaces") else { return nil }
        return (unsafeBitCast(connect, to: (@convention(c) () -> Int32).self), unsafeBitCast(copy, to: (@convention(c) (Int32) -> Unmanaged<CFArray>?).self))
    }()

    /// Of the screen with the notch.
    private static func isFullScreen() -> Bool {
        guard let spaces, let displays = spaces.copy(spaces.connect())?.takeRetainedValue() as? [[String: Any]] else { return false }
        let screen = NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.screens.first
        let number = screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID ?? CGMainDisplayID()
        let id = CGDisplayCreateUUIDFromDisplayID(number).map { CFUUIDCreateString(nil, $0.takeRetainedValue()) as String }
        let display = displays.first { $0["Display Identifier"] as? String == id } ?? displays.first
        return (display?["Current Space"] as? [String: Any])?["type"] as? Int == 4
    }
}
