import SwiftUI

/// A few words with light passing through them, for something that's being worked on. Core Animation moves it, so it costs the app nothing.
struct ShimmerText: NSViewRepresentable {
    let text: String
    let font: NSFont
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(_ text: String, font: NSFont = .preferredFont(forTextStyle: .headline)) { (self.text, self.font) = (text, font) }

    func makeNSView(context: Context) -> ShimmerView { ShimmerView(text: text, font: font) }
    func updateNSView(_ view: ShimmerView, context: Context) { view.isStill = reduceMotion }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: ShimmerView, context: Context) -> CGSize? { nsView.size }
}

final class ShimmerView: NSView {
    let size: CGSize
    private let words = CATextLayer()
    private let light = CAGradientLayer()

    init(text: String, font: NSFont) {
        let string = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor.white])
        let bounds = string.size()
        size = CGSize(width: ceil(bounds.width), height: ceil(bounds.height))
        super.init(frame: CGRect(origin: .zero, size: size))
        wantsLayer = true
        words.string = string
        words.frame = CGRect(origin: .zero, size: size)
        words.contentsScale = 2
        // Three times as wide as the words, so they're evenly dim before the light comes and after it's gone.
        light.frame = CGRect(x: -size.width, y: 0, width: size.width * 3, height: size.height)
        light.startPoint = CGPoint(x: 0, y: 0.5)
        light.endPoint = CGPoint(x: 1, y: 0.5)
        light.colors = [0.45, 0.45, 1, 0.45, 0.45].map { CGColor(gray: 0, alpha: $0) }
        light.locations = Self.away
        words.mask = light
        layer?.addSublayer(words)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityValue(text)
        animate()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    private static let away: [NSNumber] = [0, 0.1, 0.2, 0.3, 1], past: [NSNumber] = [0, 0.7, 0.8, 0.9, 1]

    var isStill = false { didSet { if isStill != oldValue { animate() } } }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        words.contentsScale = window?.backingScaleFactor ?? 2
    }

    private func animate() {
        light.removeAllAnimations()
        light.colors = [0.45, 0.45, 1, 0.45, 0.45].map { CGColor(gray: 0, alpha: isStill ? 0.8 : $0) }
        guard !isStill else { return }
        let sweep = CABasicAnimation(keyPath: "locations")
        sweep.fromValue = Self.away
        sweep.toValue = Self.past
        sweep.duration = 1.8
        sweep.repeatCount = .infinity
        sweep.isRemovedOnCompletion = false
        light.add(sweep, forKey: "sweep")
    }
}
