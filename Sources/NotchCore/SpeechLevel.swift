import Foundation

/// How loudly someone is speaking, from 0 when nobody is to 1. It learns how loud the room is, so a fan or a hissing line counts as quiet.
public struct SpeechLevel: Sendable {
    /// In decibels, as loud as it is while nobody speaks.
    private var floor = -52.0

    public init() {}

    /// `power` is the root mean square of samples between -1 and 1.
    public mutating func add(power: Float, seconds: Double) -> Double {
        // Digital silence says nothing about the room.
        guard power > 0.00001 else { return 0 }
        let loudness = 20 * log10(Double(power))
        // Down at once and up slowly: speech has pauses in it, and a fan hasn't.
        floor += loudness < floor ? (loudness - floor) * min(1, seconds * 5) : min(loudness - floor, seconds * 1.5)
        floor = min(max(floor, -65), -32)
        return min(max((loudness - floor - 9) / 32, 0), 1)
    }
}

/// Who's speaking on a call, and how loudly.
public struct CallLevels: Sendable {
    public struct Voice: Equatable, Sendable {
        public var isUser: Bool
        /// In eighths, so small changes don't redraw anything.
        public var level: Double
        public init(isUser: Bool, level: Double) { (self.isUser, self.level) = (isUser, level) }
        public static let quiet = Voice(isUser: false, level: 0)
    }

    private var mine = SpeechLevel(), theirs = SpeechLevel()
    private var heard: (mine: (level: Double, at: Double), theirs: (level: Double, at: Double)) = ((0, 0), (0, 0))

    public init() {}

    /// Sound from one side, at a time in seconds.
    public mutating func add(power: Float, seconds: Double, isUser: Bool, at time: Double) -> Voice {
        if isUser { heard.mine = (mine.add(power: power, seconds: seconds), time) } else { heard.theirs = (theirs.add(power: power, seconds: seconds), time) }
        // An app that plays nothing may send nothing either.
        let me = time - heard.mine.at < 0.4 ? heard.mine.level : 0, them = time - heard.theirs.at < 0.4 ? heard.theirs.level : 0
        // Without headphones the microphone hears them too, though not as well.
        let isUser = me > 0 && (them == 0 || me > them + 0.35), level = isUser ? me : them
        let rounded = (level * 8).rounded() / 8
        return rounded == 0 ? .quiet : Voice(isUser: isUser, level: rounded)
    }
}
