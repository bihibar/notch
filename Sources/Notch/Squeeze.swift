import AppKit
import QuartzCore

/// Opens and closes the panel the way the Dock minimizes a window: the whole picture, glass included, is squeezed through a point.
/// The window server does the bending, so nothing is laid out or drawn again while it moves. This uses the same private call the
/// system does; where it's missing, the panel simply appears.
@MainActor
final class Squeeze: NSObject {
    private struct Point { var x: Float, y: Float }
    private struct Pair { var local: Point, global: Point }
    private typealias Connection = @convention(c) () -> Int32
    private typealias Warp = @convention(c) (Int32, UInt32, Int32, Int32, UnsafeRawPointer?) -> Int32

    private static func symbol<T>(_ name: String, as type: T.Type) -> T? {
        dlsym(UnsafeMutableRawPointer(bitPattern: -2), name).map { unsafeBitCast($0, to: type) }
    }
    private let connection = Squeeze.symbol("CGSMainConnectionID", as: Connection.self)
    private let warp = Squeeze.symbol("CGSSetWindowWarp", as: Warp.self)

    private static let neck = 12.0
    private weak var window: NSWindow?
    /// The panel inside the window, open and closed. Both are centered at the top.
    var sizes: () -> (open: CGSize, closed: CGSize) = { (.zero, .zero) }
    /// Where it goes in and comes out, from the middle.
    private var origin: CGFloat = 0

    /// 0 is open, 1 squeezed away.
    private var amount = 1.0
    private var speed = 0.0
    private var target = 1.0
    private var link: CADisplayLink?
    private var last = 0.0
    private var finished: () -> Void = {}

    var isAvailable: Bool { connection != nil && warp != nil }
    var isMoving: Bool { link != nil }

    init(window: NSWindow) { self.window = window }

    /// Turning around halfway carries on from there, with the speed it had.
    func move(toOpen isOpen: Bool, at origin: CGFloat, then finished: @escaping () -> Void = {}) {
        if !isMoving {
            let reach = max(0, sizes().closed.width / 2 - 45 - Self.neck)
            self.origin = min(reach, max(-reach, origin))
            amount = isOpen ? 1 : 0
            speed = 0
        }
        target = isOpen ? 0 : 1
        self.finished = finished
        apply()
        guard link == nil else { return }
        last = 0
        link = window?.contentView?.displayLink(target: self, selector: #selector(step))
        link?.add(to: .main, forMode: .common)
    }

    @objc private func step(_ link: CADisplayLink) {
        // The first frame often comes late, after the content was put together. Time starts with it.
        defer { last = link.targetTimestamp }
        guard last > 0 else { return }
        var time = min(1.0 / 30, link.targetTimestamp - last)
        // A spring that never overshoots.
        let stiffness = target == 0 ? 15.0 : 17.0
        while time > 0 {
            let dt = min(time, 1.0 / 240)
            speed += (stiffness * stiffness * (target - amount) - 2 * stiffness * speed) * dt
            amount += speed * dt
            time -= dt
        }
        if abs(target - amount) < 0.002, abs(speed) < 0.05 {
            link.invalidate()
            self.link = nil
            amount = target
            finished()
            reset()
        } else {
            apply()
        }
    }

    private func reset() {
        guard let window, let connection, let warp else { return }
        _ = warp(connection(), UInt32(window.windowNumber), 0, 0, nil)
    }

    private static func smooth(_ x: Double) -> Double { let x = min(1, max(0, x)); return x * x * (3 - 2 * x) }

    private func apply() {
        guard let window, let connection, let warp else { return }
        let (openSize, notch) = sizes()
        let size = window.frame.size, middle = size.width / 2, top = notch.height
        // Until the open panel is laid out, its size isn't known.
        let isKnown = openSize.height > top + 20
        let height = isKnown ? openSize.height - top : size.height - top, half = (isKnown ? openSize.width : NotchView.expandedWidth) / 2
        let screenTop = (NSScreen.screens.first?.frame.maxY ?? 0) - window.frame.maxY, screenLeft = window.frame.minX
        // First the sides bend in, then it's drawn up through the opening.
        let bend = Self.smooth(amount / 0.55), pull = Self.smooth((amount - 0.08) / 0.92)
        let rows = 44, slot = 45.0
        var mesh: [Pair] = []
        func add(_ y: Double, to newY: Double, left: Double, right: Double) {
            for x in [middle - half - 12, middle, middle + half + 12] {
                let t = (x - (middle - half)) / (half * 2)
                mesh.append(Pair(local: Point(x: Float(x), y: Float(y)), global: Point(x: Float(screenLeft + left + (right - left) * t), y: Float(screenTop + newY))))
            }
        }
        // The strip beside the notch only gets narrower.
        let strip = half + (notch.width / 2 - half) * Self.smooth(amount)
        add(0, to: 0, left: middle - strip, right: middle + strip)
        add(top - 0.5, to: top - 0.5, left: middle - strip, right: middle + strip)
        for row in 0...rows {
            // Closer together at the top, where it curves most.
            let v = pow(Double(row) / Double(rows), 1.7), u = v * (1 - pull), open = Self.smooth(u)
            var left = middle - half + (half + origin - slot) * (1 - open) * bend
            var right = middle + half - (half - origin - slot) * (1 - open) * bend
            // Rounds the corner between the notch and what hangs from it.
            let down = min(1, height * u / Self.neck), curve = 1 - sqrt(1 - (1 - down) * (1 - down))
            left += min(0, max(-Self.neck, middle - strip - left)) * curve
            right += max(0, min(Self.neck, middle + strip - right)) * curve
            add(top + height * v, to: top + height * u, left: left, right: right)
        }
        add(max(size.height, top + height + 1), to: top + height * (1 - pull) + 0.5, left: middle - half, right: middle + half)
        _ = mesh.withUnsafeBytes { warp(connection(), UInt32(window.windowNumber), 3, Int32(rows + 4), $0.baseAddress) }
    }
}
