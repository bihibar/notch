import AppKit
import SwiftUI

/// Apple's Liquid Glass, tuned to look like glass. At this size the system's own setting blurs so much that nothing is seen to bend.
/// The tuning reaches into the effect's private settings; where they're missing, it simply stays the system's standard glass.
@available(macOS 26.0, *)
struct ClearGlass: NSViewRepresentable {
    var cornerRadius: CGFloat

    func makeNSView(context: Context) -> TunedGlassView {
        let view = TunedGlassView()
        view.style = .clear
        view.cornerRadius = cornerRadius
        view.contentView = NSView()
        return view
    }

    func updateNSView(_ view: TunedGlassView, context: Context) { view.cornerRadius = cornerRadius }
}

@available(macOS 26.0, *)
final class TunedGlassView: NSGlassEffectView {
    private static let tuning: [String: Double] = [
        "inputBlurRadius": 2.2,
        "inputInnerRefractionAmount": -95,
        "inputInnerRefractionHeight": 34,
        "inputKeyFillHighlightAmount": 0.75,
    ]

    private var observer: CFRunLoopObserver?
    private var settled = 0.0

    override func layout() {
        super.layout()
        retune()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { stop() } else { retune() }
    }

    /// AppKit writes its own values on every step of a size change, at the end of the update. So until the size has settled,
    /// have the last word in each pass of the run loop. After that, nothing runs.
    private func retune() {
        guard window != nil, !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency else { return }
        settled = CACurrentMediaTime() + 0.6
        guard observer == nil else { return }
        let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, .max) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.passEnded() }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        self.observer = observer
        // The observer only runs when something else wakes the app, so make sure there's a last time.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in self?.needsDisplay = true }
    }

    private func passEnded() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let changed = layer.map(tune) ?? false
        CATransaction.commit()
        if changed { CATransaction.flush() }
        if CACurrentMediaTime() > settled { stop() }
    }

    private func stop() {
        observer.map { CFRunLoopObserverInvalidate($0) }
        observer = nil
    }

    /// Whether anything had to be put back.
    private func tune(_ layer: CALayer) -> Bool {
        var changed = false
        for case let filter as NSObject in layer.filters ?? [] {
            guard filter.responds(to: Selector(("inputKeys"))), filter.responds(to: NSSelectorFromString("name")),
                  let name = filter.value(forKey: "name") as? String, name == "glassBackground",
                  let keys = filter.value(forKey: "inputKeys") as? [String] else { continue }
            for (key, value) in Self.tuning where keys.contains(key) {
                let path = "filters.\(name).\(key)"
                guard layer.value(forKeyPath: path) as? Double != value else { continue }
                layer.setValue(value, forKeyPath: path)
                changed = true
            }
            // Drawn at half resolution otherwise, which is a blur of its own.
            if layer.responds(to: NSSelectorFromString("setScale:")), layer.value(forKey: "scale") as? Double != 1 {
                layer.setValue(1, forKey: "scale")
                changed = true
            }
        }
        for sublayer in layer.sublayers ?? [] where tune(sublayer) { changed = true }
        return changed
    }
}
