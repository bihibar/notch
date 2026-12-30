import AppKit
import Combine

/// Light coming out of the panel's own bottom edge while the user talks. It rises with the user's voice, and rolls
/// on its own while the assistant talks.
///
/// The light is a tiny picture that the graphics chip stretches, so a frame costs next to nothing, and nothing is drawn while it's quiet.
enum VoiceGlow {
    enum Mood { case listening, thinking, talking }

    static let height: CGFloat = 200
}

final class GlowView: NSView {
    var mood = VoiceGlow.Mood.listening { didSet { if mood != oldValue { wake() } } }
    var isStill = false

    private typealias Color = SIMD3<Float>
    private static let columns = 120, rows = 72
    private static let tint: Color = [0.13, 0.40, 1.0]

    private let level: VoiceLevel
    private var voice: AnyCancellable?
    private var link: CADisplayLink?
    private let light = CALayer(), line = CAGradientLayer(), path = CAShapeLayer(), ends = CAGradientLayer()
    private var pixels = [UInt8](repeating: 0, count: columns * rows * 4)
    /// How far each spot is from the panel's edge, with its rounded corners. Changes only with the size.
    private var edge = [Float](repeating: 0, count: columns * rows)
    private var last = 0.0, time = 0.0
    /// Eased towards what's going on, so moods blend into each other.
    private var wave: Float = 0, loudness: Float = 0

    init(level: VoiceLevel) {
        self.level = level
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        light.magnificationFilter = .linear
        line.startPoint = CGPoint(x: 0, y: 0.5)
        line.endPoint = CGPoint(x: 1, y: 0.5)
        path.fillColor = nil
        path.strokeColor = .white
        path.lineWidth = 2
        // Up the sides it fades out.
        ends.colors = [CGColor(gray: 0, alpha: 1), CGColor(gray: 0, alpha: 1), CGColor(gray: 0, alpha: 0)]
        ends.startPoint = CGPoint(x: 0.5, y: 0)
        ends.endPoint = CGPoint(x: 0.5, y: 1)
        path.mask = ends
        line.mask = path
        layer?.addSublayer(light)
        layer?.addSublayer(line)
        voice = level.$value.sink { [weak self] value in if value > 0.05 { self?.wake() } }
    }

    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        light.frame = bounds
        line.frame = bounds
        path.frame = bounds
        ends.frame = bounds
        ends.locations = [0, NSNumber(value: 20 / max(1, bounds.height)), NSNumber(value: 84 / max(1, bounds.height))]
        path.contentsScale = window?.backingScaleFactor ?? 2
        measure()
        draw()
        CATransaction.commit()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        link?.invalidate()
        link = nil
        guard window != nil else { return }
        let link = displayLink(target: self, selector: #selector(tick))
        // Soft light doesn't need more, and it halves the work.
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 24, maximum: 30, preferred: 30)
        link.add(to: .main, forMode: .common)
        self.link = link
        wake()
    }

    private func wake() {
        guard let link, link.isPaused || last == 0 else { return }
        last = CACurrentMediaTime()
        link.isPaused = false
    }

    @objc private func tick() {
        let now = CACurrentMediaTime(), step = min(0.1, now - last)
        last = now
        func ease(_ value: inout Float, to target: Float, over seconds: Double) { value += (target - value) * Float(1 - exp(-step / seconds)) }
        let movement: Float = isStill ? 0 : mood == .talking ? 1 : mood == .thinking ? 0.35 : 0
        let heard = mood == .listening && !isStill ? Float(level.value) : 0
        ease(&wave, to: movement, over: 0.3)
        ease(&loudness, to: heard, over: heard > loudness ? 0.06 : 0.22)
        time += step * (mood == .thinking ? 0.7 : 1)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        draw()
        CATransaction.commit()
        // Nothing left to move: stop until there's a voice or a new mood.
        if movement == 0, wave < 0.004, loudness < 0.02, heard < 0.02 { link?.isPaused = true }
    }

    private func measure() {
        guard bounds.width > 0, bounds.height > 0 else { return }
        let inset = NotchShape.flare, radius = NotchShape.openRadius, half = bounds.width / 2 - inset
        for row in 0..<Self.rows {
            let y = bounds.height * (1 - (CGFloat(row) + 0.5) / CGFloat(Self.rows))
            for column in 0..<Self.columns {
                let x = abs(bounds.width * (CGFloat(column) + 0.5) / CGFloat(Self.columns) - bounds.width / 2)
                let side = half - x, isCorner = side < radius && y < radius
                let distance = isCorner ? radius - hypot(radius - side, radius - y) : min(side, y)
                edge[row * Self.columns + column] = Float(max(0, distance))
            }
        }
        // The edge itself: down one side, around the corners and up the other.
        let shape = CGMutablePath(), left = inset + 1, right = bounds.width - inset - 1, corner = radius - 1
        shape.move(to: CGPoint(x: left, y: 90))
        shape.addArc(tangent1End: CGPoint(x: left, y: 1), tangent2End: CGPoint(x: bounds.midX, y: 1), radius: corner)
        shape.addArc(tangent1End: CGPoint(x: right, y: 1), tangent2End: CGPoint(x: right, y: 90), radius: corner)
        shape.addLine(to: CGPoint(x: right, y: 90))
        path.path = shape
    }

    /// How far up the light reaches here, in points.
    private func reach(_ x: Float) -> Float {
        let t = Float(time), middle = 1 - (2 * x - 1) * (2 * x - 1)
        // Speech comes and goes in syllables, so the light does too.
        let swell = 0.7 + 0.3 * sin(t * 5.1) * sin(t * 2.3 + 1)
        let moving = (sin(x * 5.2 - t * 1.9) * 15 + sin(x * 9.4 + t * 2.7) * 7) * swell
        return max(16, 40 + 10 * middle + wave * (20 + moving * 1.5) + loudness * (22 + 46 * middle))
    }

    private func draw() {
        guard bounds.width > 0, bounds.height > 0 else { return }
        let tint = Self.tint, columns = Self.columns, rows = Self.rows, rowHeight = Float(bounds.height) / Float(rows)
        for column in 0..<columns {
            let x = (Float(column) + 0.5) / Float(columns), reach = reach(x)
            // From the bottom up, each row dimmer than the one below by the same part.
            let fade = exp(-rowHeight / reach)
            var body = exp(-rowHeight / 2 / reach)
            for row in stride(from: rows - 1, through: 0, by: -1) {
                let index = row * columns + column
                let near = exp(-edge[index] / 7) * min(1, body * 1.5)
                let top = min(1, Float(row) / 16)
                // The glass still shows through where it's brightest.
                let alpha = min(1, body * 0.72 + near * 0.4) * top
                let shade = (tint + (Color(repeating: 1) - tint) * near * 0.5) * alpha * 255
                // A little noise, or the long fades would show as bands.
                let noise = Float((column &* 73 &+ row &* 151) & 63) / 64
                pixels[index * 4] = UInt8(min(255, shade.x + noise))
                pixels[index * 4 + 1] = UInt8(min(255, shade.y + noise))
                pixels[index * 4 + 2] = UInt8(min(255, shade.z + noise))
                pixels[index * 4 + 3] = UInt8(min(255, alpha * 255 + 1))
                body *= fade
            }
        }
        if let data = CFDataCreate(nil, pixels, pixels.count), let provider = CGDataProvider(data: data) {
            light.contents = CGImage(width: columns, height: rows, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: columns * 4,
                                     space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                     provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        }
        line.colors = (0...8).map { step -> CGColor in
            let x = Float(step) / 8, glow = tint + (Color(repeating: 1) - tint) * 0.7
            // Brightest where the light is, and gone before the sides.
            let strength = min(1, min(x, 1 - x) * 5) * min(1, reach(x) / 62)
            return CGColor(srgbRed: CGFloat(glow.x), green: CGFloat(glow.y), blue: CGFloat(glow.z), alpha: CGFloat(strength))
        }
    }
}
