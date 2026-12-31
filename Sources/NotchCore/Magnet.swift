import Foundation

/// On a screen without a notch, the panel's place at the top edge leans out toward a pointer that comes near.
public struct Magnet: Equatable, Sendable {
    /// From 0, too far away, to 1, on it.
    public var pull = 0.0
    /// Where the pointer is from the middle, from -1 on the left to 1 on the right.
    public var side = 0.0

    /// Far enough to be noticed on the way, and near enough not to appear over every menu.
    public static let reach = 140.0

    public init() {}

    /// `x` is from the middle and `y` down from the top edge.
    public init(x: Double, y: Double, width: Double, height: Double) {
        let far = hypot(max(0, abs(x) - width / 2), max(0, y - height))
        guard far < Self.reach else { return }
        let near = 1 - far / Self.reach
        // Hardly anything at first, then more and more, as a magnet does.
        pull = near * near * (3 - 2 * near)
        side = max(-1, min(1, x / (width / 2 + Self.reach)))
    }
}
