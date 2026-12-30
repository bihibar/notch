import AppKit

/// Lies over the closed notch and tells when the pointer arrives, or something is dragged there. Following the pointer everywhere
/// instead would wake the app at every movement of the mouse, all day.
@MainActor
final class HoverSensor {
    private final class Area: NSView {
        var onEnter: () -> Void = {}

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        }

        override func mouseEntered(with event: NSEvent) { onEnter() }
        // The panel takes it from here.
        override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation { onEnter(); return [] }
    }

    let window = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    private let area = Area()
    var onShow: (NSWindow) -> Void = { _ in }

    init(level: NSWindow.Level, behavior: NSWindow.CollectionBehavior, onEnter: @escaping () -> Void) {
        window.level = level
        window.collectionBehavior = behavior
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.hidesOnDeactivate = false
        window.animationBehavior = .none
        window.ignoresMouseEvents = false
        window.setAccessibilityElement(false)
        area.onEnter = onEnter
        area.registerForDraggedTypes([.fileURL, .png, .tiff])
        window.contentView = area
    }

    func place(_ frame: NSRect) {
        guard window.frame != frame else { return }
        window.setFrame(frame, display: false)
    }

    /// Only while the notch is closed: clicks on the open panel belong to the panel.
    var isOn = false {
        didSet {
            guard isOn != oldValue else { return }
            if isOn { window.orderFrontRegardless(); onShow(window) } else { window.orderOut(nil) }
        }
    }
}
