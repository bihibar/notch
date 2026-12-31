import Foundation

/// Turns how far a laptop is open into the white keys of a small keyboard, two octaves from C to C.
public struct HingeKeys: Equatable, Sendable {
    public static let count = 15
    /// Degrees for one key. The sensor gives whole degrees.
    static let step = 3.0

    /// The angle at which the lowest key starts.
    let low: Double
    public private(set) var key: Int

    /// Where the screen is now becomes the middle, as long as it can still be tilted far enough both ways.
    public init(angle: Double) {
        low = min(85, max(50, angle - Self.step * Double(Self.count) / 2))
        key = 0
        key = nearest(angle)
    }

    private func nearest(_ angle: Double) -> Int { min(Self.count - 1, max(0, Int(((angle - low) / Self.step).rounded(.down)))) }

    /// On the edge between two keys it stays with the one it's on, or they'd alternate.
    public mutating func move(to angle: Double) {
        let start = low + Double(key) * Self.step
        guard angle < start - 0.5 || angle > start + Self.step + 0.5 else { return }
        key = nearest(angle)
    }

    /// The key under a finger, from 0 at the left of the trackpad to 1 at its right. Like the hinge, it holds on to the key it's on.
    public static func key(at place: Double, from old: Int? = nil) -> Int {
        let exact = place * Double(count)
        if let old, exact > Double(old) - 0.2, exact < Double(old) + 1.2 { return old }
        return min(count - 1, max(0, Int(exact.rounded(.down))))
    }

    /// Half steps above the lowest C.
    public static func note(ofKey key: Int) -> Int { key / 7 * 12 + [0, 2, 4, 5, 7, 9, 11][key % 7] }

    public static func name(ofNote note: Int) -> String { ["C", "C♯", "D", "D♯", "E", "F", "F♯", "G", "G♯", "A", "A♯", "B"][note % 12] }

    /// The first thing said in a chat that brings it out, however it's written.
    public static func isInvitation(_ text: String) -> Bool { String(text.lowercased().filter(\.isLetter)) == "letshavefun" }
}
