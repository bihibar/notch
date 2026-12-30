import AppKit

/// Apple's Liquid Glass, tuned to look like glass. At this size the system's own setting blurs so much that nothing is seen to bend.
/// The tuning reaches into the effect's private settings; where they're missing, it simply stays the system's standard glass.
@available(macOS 26.0, *)
final class TunedGlassView: NSGlassEffectView {
    private static let tuning: [String: Double] = [
        "inputBlurRadius": 2.2,
        "inputInnerRefractionAmount": -95,
        "inputInnerRefractionHeight": 34,
        "inputKeyFillHighlightAmount": 0.75,
    ]

    private var settled = CGSize.zero

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        settled = .zero
    }

    override func updateLayer() {
        super.updateLayer()
        if let layer { tune(layer) }
    }

    /// AppKit writes its own values whenever the size changes. Has it done now, and puts these back in the same update: in an
    /// update of their own, the glass would be missing for a frame.
    func settle() {
        guard window != nil, bounds.size != settled, !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency else { return }
        settled = bounds.size
        layoutSubtreeIfNeeded()
        if let layer {
            // Not the view's own `displayIfNeeded`: that lays out everything else in the window first.
            Self.display(layer)
            tune(layer)
        }
        // Once more after AppKit's own turn, in case it held something back.
        DispatchQueue.main.async { [weak self] in if let layer = self?.layer { self?.tune(layer) } }
    }

    private static func display(_ layer: CALayer) {
        layer.displayIfNeeded()
        layer.sublayers?.forEach(display)
    }

    /// Touches only what differs. Even an empty transaction would wake the app again, over and over.
    private func tune(_ layer: CALayer) {
        for case let filter as NSObject in layer.filters ?? [] {
            guard filter.responds(to: Selector(("inputKeys"))), filter.responds(to: NSSelectorFromString("name")),
                  let name = filter.value(forKey: "name") as? String, name == "glassBackground",
                  let keys = filter.value(forKey: "inputKeys") as? [String] else { continue }
            for (key, value) in Self.tuning where keys.contains(key) {
                let path = "filters.\(name).\(key)"
                guard layer.value(forKeyPath: path) as? Double != value else { continue }
                put(value, at: path, in: layer)
            }
            // Drawn at half resolution otherwise, which is a blur of its own.
            if layer.responds(to: NSSelectorFromString("setScale:")), layer.value(forKey: "scale") as? Double != 1 {
                put(1, at: "scale", in: layer)
            }
        }
        layer.sublayers?.forEach(tune)
    }

    private func put(_ value: Double, at path: String, in layer: CALayer) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.setValue(value, forKeyPath: path)
        CATransaction.commit()
    }
}
