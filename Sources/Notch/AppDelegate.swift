import AppKit
import SwiftUI

/// Sits above the menu bar without ever taking focus from the app in use.
private final class NotchPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    // AppKit would otherwise push the window down below the menu bar.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

private final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let model = AppModel()
    private var panel: NSPanel!
    private var monitors: [Any?] = []
    private var pointerTimer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        panel = NotchPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                           backing: .buffered, defer: false)
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 2)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        let view = FirstClickHostingView(rootView: NotchView(model: model))
        view.sizingOptions = []
        view.safeAreaRegions = []
        panel.contentView = view

        placePanel()
        NotificationCenter.default.addObserver(self, selector: #selector(placePanel),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        panel.orderFrontRegardless()
        model.start()

        let moves: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged]
        monitors = [
            NSEvent.addGlobalMonitorForEvents(matching: moves) { [weak self] _ in self?.trackPointer() },
            NSEvent.addLocalMonitorForEvents(matching: moves) { [weak self] in self?.trackPointer(); return $0 },
        ]
        startPointerTimer()
    }

    @objc private func placePanel() {
        guard let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.screens.first
        else { return }
        if let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            model.notchSize = CGSize(width: right.minX - left.maxX, height: screen.safeAreaInsets.top)
        } else {
            let menuBar = screen.frame.maxY - screen.visibleFrame.maxY
            model.notchSize = CGSize(width: 140, height: menuBar > 0 ? menuBar : 24)
        }
        let size = CGSize(width: 480, height: min(640, screen.frame.height))
        panel.setFrame(NSRect(x: (screen.frame.midX - size.width / 2).rounded(), y: screen.frame.maxY - size.height,
                              width: size.width, height: size.height), display: true)
    }

    /// The window is larger than what's drawn, so it only takes clicks while the pointer is over the panel.
    private func trackPointer() {
        let pointer = NSEvent.mouseLocation, frame = panel.frame
        let closed = model.collapsedSize
        let width = model.isExpanded ? max(model.panelSize.width, closed.width) : closed.width
        let height = model.isExpanded ? max(model.panelSize.height, closed.height) : closed.height
        // Reaches past the top edge, where the pointer rests when pushed against it.
        let area = NSRect(x: frame.midX - width / 2, y: frame.maxY - height, width: width, height: height + 10)
        let inside = area.contains(pointer)
        guard inside != model.isExpanded else { return }
        model.setExpanded(inside)
        panel.ignoresMouseEvents = !inside
        startPointerTimer()
    }

    /// Move events can be missed, for example when another app takes over; this catches up.
    private func startPointerTimer() {
        pointerTimer?.invalidate()
        let timer = Timer(timeInterval: model.isExpanded ? 0.15 : 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.trackPointer() }
        }
        timer.tolerance = model.isExpanded ? 0.05 : 1
        RunLoop.main.add(timer, forMode: .common)
        pointerTimer = timer
    }
}
