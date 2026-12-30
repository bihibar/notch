/// Whether to tuck away the status beside the notch during a swipe to Mission Control. It goes one way or the other as soon as the
/// fingers do, and never rests in between when they stop halfway.
/// From one desktop straight to the next it stays where it is, like the notch itself.
public struct SwipeTuck: Equatable, Sendable {
    /// Far enough to be meant, in either direction. A whole swipe is about 0.6.
    private static let step = 0.06

    public var isMissionControl = false
    public var isMoving = false
    /// The fingers are on their way to the other side.
    private var isCrossing = false
    /// The nearest or farthest they've been since they last turned.
    private var turn = 0.0
    private var isSideways = false
    private var isUp = false
    /// Up opens Mission Control and down leaves it. The other way does nothing.
    private var leadsSomewhere: Bool { !isSideways && isUp != isMissionControl }

    public init() {}

    /// Where it belongs when nothing moves: 1 is tucked away.
    public var rest: Double { isMissionControl ? 1 : 0 }

    /// `progress` runs from 0 to about 1 either way, and below 0 for up.
    public mutating func moved(_ progress: Double, isSideways: Bool) -> Double {
        let distance = abs(progress)
        if !isMoving { isCrossing = false; turn = 0 }
        isMoving = true
        self.isSideways = isSideways
        isUp = progress < 0
        if isCrossing {
            turn = max(turn, distance)
            if turn - distance > Self.step { isCrossing = false; turn = distance }
        } else {
            turn = min(turn, distance)
            if distance - turn > Self.step { isCrossing = true; turn = distance }
        }
        return current
    }

    public var current: Double { isMoving && leadsSomewhere && isCrossing ? 1 - rest : rest }

    public mutating func ended(wentThrough: Bool, isSideways: Bool) -> Double {
        isMoving = false
        guard wentThrough, isCrossing, leadsSomewhere else { return rest }
        isMissionControl.toggle()
        return rest
    }
}
