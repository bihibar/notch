import AppKit

/// A space of its own above all desktops, so the notch stays where it is while they slide past beneath it. A window that merely joins
/// every desktop slides along with each. macOS has no public way for this; where the functions are missing, nothing changes.
@MainActor
final class OverlaySpace {
    private typealias Connection = @convention(c) () -> Int32
    private typealias Create = @convention(c) (Int32, Int32, CFDictionary?) -> UInt64
    private typealias SetLevel = @convention(c) (Int32, UInt64, Int32) -> Int32
    private typealias Change = @convention(c) (Int32, CFArray) -> Int32
    private typealias Add = @convention(c) (Int32, CFArray, CFArray) -> Int32

    private let connection: Int32
    private let space: UInt64
    private let add: Add

    init?() {
        guard let library = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY) else { return nil }
        func find<T>(_ name: String, _ type: T.Type) -> T? { dlsym(library, name).map { unsafeBitCast($0, to: type) } }
        guard let connect = find("SLSMainConnectionID", Connection.self), let create = find("SLSSpaceCreate", Create.self),
              let setLevel = find("SLSSpaceSetAbsoluteLevel", SetLevel.self), let show = find("SLSShowSpaces", Change.self),
              let add = find("SLSAddWindowsToSpaces", Add.self) else { return nil }
        connection = connect()
        space = create(connection, 1, nil)
        self.add = add
        guard space != 0 else { return nil }
        // Above the desktops and full-screen apps, below the lock screen.
        _ = setLevel(connection, space, 100)
        _ = show(connection, [NSNumber(value: space)] as CFArray)
    }

    /// Once the window is on the screen. macOS removes the space when the app quits.
    func hold(_ window: NSWindow) {
        guard window.windowNumber > 0 else { return }
        _ = add(connection, [NSNumber(value: window.windowNumber)] as CFArray, [NSNumber(value: space)] as CFArray)
    }
}
