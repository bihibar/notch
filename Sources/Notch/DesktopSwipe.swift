import AppKit
import NotchCore

/// Follows the swipe that opens Mission Control, so the notch can move along with the fingers.
/// macOS sends these events only during such a swipe, so there's no work in between. Without the Accessibility permission, only
/// the end of it is known.
@MainActor
final class DesktopSwipe {
    /// How far the status beside the notch is tucked away, from 0 to 1, and how long it may take to get there.
    private let onChange: (_ tucked: Double, _ duration: Double) -> Void
    private var tuck = SwipeTuck()
    private var tap: CFMachPort?
    private var changes = 0
    private var shown = 0.0
    private let queue = DispatchQueue(label: "mission control", qos: .userInteractive)
    /// Mission Control hides windows of this kind, and macOS reports that.
    private let witness = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    private var observer: NSObjectProtocol?

    init(onChange: @escaping (_ tucked: Double, _ duration: Double) -> Void) {
        self.onChange = onChange
        witness.collectionBehavior = [.canJoinAllSpaces, .transient, .fullScreenAuxiliary, .ignoresCycle]
        // Above everything of this app, or being covered would look the same.
        witness.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 4)
        witness.isOpaque = false
        witness.backgroundColor = .clear
        witness.hasShadow = false
        witness.hidesOnDeactivate = false
        witness.animationBehavior = .none
        witness.ignoresMouseEvents = true
        witness.setAccessibilityElement(false)
        observer = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: witness, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if !self.tuck.isMoving { self.settle(self.isHidden, over: 0.28) }
            }
        }
    }

    /// Anywhere on the screen the notch is on.
    func place(at point: CGPoint) {
        witness.setFrame(NSRect(x: point.x, y: point.y, width: 8, height: 8), display: false)
        witness.orderFrontRegardless()
    }

    /// Again when the permission may have been given since.
    func start() {
        guard tap == nil, AXIsProcessTrusted() else { return }
        // The Dock's own gesture events, which have no public name.
        let gesture: UInt64 = 1 << 30
        tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .listenOnly, eventsOfInterest: gesture, callback: { _, type, event, context in
            let swipe = Unmanaged<DesktopSwipe>.fromOpaque(context!).takeUnretainedValue()
            MainActor.assumeIsolated {
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    if let tap = swipe.tap { CGEvent.tapEnable(tap: tap, enable: true) }
                } else {
                    swipe.moved(event)
                }
            }
            return nil
        }, userInfo: Unmanaged.passUnretained(self).toOpaque())
        guard let tap else { return }
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
    }

    /// Mission Control has it hidden. It comes back within a few hundredths of a second when Mission Control starts to close.
    private var isHidden: Bool { !witness.occlusionState.contains(.visible) }

    private func moved(_ event: CGEvent) {
        let motion = event.getIntegerValueField(CGEventField(rawValue: 123)!), phase = event.getIntegerValueField(CGEventField(rawValue: 134)!)
        guard motion == 1 || motion == 2 else { return }
        let progress = event.getDoubleValueField(CGEventField(rawValue: 124)!)
        let isSideways = motion == 1
        guard phase & (4 | 8) != 0 else {
            changes += 1
            show(tuck.moved(progress, isSideways: isSideways), over: 0.28)
            // The end can go missing.
            later(3) { $0.tuck.isMoving = false; $0.settle($0.isHidden, over: 0.28) }
            return
        }
        changes += 1
        show(tuck.ended(wentThrough: phase & 8 == 0, isSideways: isSideways), over: 0.25)
        // What the fingers seemed to want isn't always what macOS does, above all when they let go early.
        verify(until: Date().addingTimeInterval(0.9))
    }

    /// Looks until macOS has made up its mind.
    private func verify(until end: Date) {
        later(0.1) { swipe in
            if swipe.isHidden == swipe.tuck.isMissionControl {
                if swipe.isHidden { swipe.guardOpen() }
                return
            }
            guard Date() < end else { swipe.settle(swipe.isHidden, over: 0.28); return }
            // It takes until it's fully open to hide the witness, but it's gone at once when it isn't opening after all.
            let current = swipe.changes
            swipe.look { swipe, isOnScreen in
                guard current == swipe.changes else { return }
                if swipe.tuck.isMissionControl, !isOnScreen { swipe.settle(false, over: 0.28) } else { swipe.verify(until: end) }
            }
        }
    }

    private func settle(_ isOpen: Bool, over duration: Double) {
        changes += 1
        tuck.isMissionControl = isOpen
        show(tuck.rest, over: duration)
        if isOpen { guardOpen() }
    }

    /// So it can never stay away for good.
    private func guardOpen() {
        later(1) { swipe in
            let current = swipe.changes
            swipe.look { swipe, isOnScreen in
                guard current == swipe.changes else { return }
                if isOnScreen { swipe.guardOpen() } else { swipe.settle(false, over: 0.28) }
            }
        }
    }

    private func show(_ tucked: Double, over duration: Double) {
        guard tucked != shown else { return }
        shown = tucked
        onChange(tucked, duration)
    }

    private func later(_ delay: Double, _ action: @escaping (DesktopSwipe) -> Void) {
        let current = changes
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            if let self, current == changes { action(self) }
        }
    }

    private func look(_ answer: @escaping (_ swipe: DesktopSwipe, _ isOnScreen: Bool) -> Void) {
        queue.async {
            let isOnScreen = Self.isMissionControlOnScreen()
            DispatchQueue.main.async { MainActor.assumeIsolated { answer(self, isOnScreen) } }
        }
    }

    /// The layers it draws the desktops and their names on.
    nonisolated private static func isMissionControlOnScreen() -> Bool {
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        return windows.contains { window in
            let layer = window[kCGWindowLayer as String] as? Int
            return (layer == 14 || layer == 19) && window[kCGWindowOwnerName as String] as? String == "WindowManager"
        }
    }
}
