import SwiftUI

/// The system's spinner, drawn as small as the other symbols. SwiftUI's own redraws inside the app on every frame, which is costly for
/// something on screen for hours; Core Animation runs this without waking the app.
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
    private static let count = 8, diameter: CGFloat = 2.6
    /// As wide as the circles that stand for the other states.
    static let size = CGSize(width: 14, height: 14)

    private let ring = CALayer()

    var isAnimated = false {
        didSet { if isAnimated != oldValue { animate() } }
    }

    init() {
        super.init(frame: CGRect(origin: .zero, size: Self.size))
        wantsLayer = true
        ring.frame = CGRect(origin: .zero, size: Self.size)
        for index in 0..<Self.count {
            let dot = CALayer(), angle = CGFloat(index) / CGFloat(Self.count) * 2 * .pi, radius = (Self.size.width - Self.diameter) / 2
            dot.bounds = CGRect(x: 0, y: 0, width: Self.diameter, height: Self.diameter)
            dot.position = CGPoint(x: Self.size.width / 2 + sin(angle) * radius, y: Self.size.height / 2 + cos(angle) * radius)
            dot.cornerRadius = Self.diameter / 2
            dot.backgroundColor = .white
            dot.opacity = Float(0.2 + 0.8 * pow(Double(index + 1) / Double(Self.count), 1.6))
            ring.addSublayer(dot)
        }
        layer?.addSublayer(ring)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    private func animate() {
        ring.removeAllAnimations()
        guard isAnimated else { return }
        // From dot to dot, eight times a round, so it's drawn eight times and not sixty.
        let turn = CAKeyframeAnimation(keyPath: "transform.rotation.z")
        turn.values = (0..<Self.count).map { -Double($0) / Double(Self.count) * 2 * .pi }
        turn.keyTimes = (0...Self.count).map { NSNumber(value: Double($0) / Double(Self.count)) }
        turn.calculationMode = .discrete
        turn.duration = 1
        turn.repeatCount = .infinity
        turn.isRemovedOnCompletion = false
        turn.preferredFrameRateRange = CAFrameRateRange(minimum: 8, maximum: 15, preferred: 8)
        ring.add(turn, forKey: "turn")
    }
}
