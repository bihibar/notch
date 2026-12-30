import SwiftUI

/// Three dots that light up in turn. SwiftUI's symbol effects redraw inside the app on every frame,
/// which is costly for something on screen for hours; Core Animation runs these without waking the app.
struct WorkingDots: NSViewRepresentable {
    var opacity: Float = 1
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeNSView(context: Context) -> DotsView { DotsView() }

    func updateNSView(_ view: DotsView, context: Context) {
        view.layer?.opacity = opacity
        view.isAnimated = !reduceMotion
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: DotsView, context: Context) -> CGSize? { DotsView.size }
}

final class DotsView: NSView {
    private static let diameter: CGFloat = 3, gap: CGFloat = 2.5
    static let size = CGSize(width: diameter * 3 + gap * 2, height: diameter)

    private let dots = (0..<3).map { index in
        let dot = CALayer()
        dot.frame = CGRect(x: CGFloat(index) * (diameter + gap), y: 0, width: diameter, height: diameter)
        dot.cornerRadius = diameter / 2
        dot.backgroundColor = .white
        return dot
    }

    var isAnimated = false {
        didSet { if isAnimated != oldValue { animate() } }
    }

    init() {
        super.init(frame: CGRect(origin: .zero, size: Self.size))
        wantsLayer = true
        dots.forEach { layer?.addSublayer($0) }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    private func animate() {
        for (index, dot) in dots.enumerated() {
            dot.removeAllAnimations()
            guard isAnimated else { continue }
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = [0.3, 1, 0.3, 0.3]
            fade.keyTimes = [0, 0.25, 0.5, 1]
            fade.duration = 1.2
            fade.timeOffset = fade.duration - Double(index) * 0.2
            fade.repeatCount = .infinity
            fade.isRemovedOnCompletion = false
            // Slow fades don't need the display's full rate.
            fade.preferredFrameRateRange = CAFrameRateRange(minimum: 8, maximum: 20, preferred: 15)
            dot.add(fade, forKey: "fade")
        }
    }
}
