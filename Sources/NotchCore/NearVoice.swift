import Foundation

/// Tells the user's voice from others in the room by how loud it is: someone two steps away is much quieter at the microphone.
/// Anything that isn't the user's never gets as far as being turned into words.
public struct NearVoice: Sendable {
    public enum Sound: Equatable, Sendable {
        case nothing
        case speaking
        /// Between two words, or the end of one.
        case fading
    }

    /// The user's usual loudness, in decibels. Learned from what they say.
    public private(set) var own: Double?
    /// The same from the last time, before anything was said this time.
    private var before: Double?
    private var floor = -55.0, power = 0.0
    private var isOpen = false, rising = 0.0, fading = 0.0
    /// Loudness of the current utterance.
    private var heard: [Double] = []
    /// Seconds of speech that was taken for someone else's, before the user has said anything.
    private var turnedAway = 0.0

    public init() {}

    /// A new conversation. They may be sitting somewhere else now.
    public mutating func begin() {
        before = own ?? before
        own = nil
        heard = []
        (isOpen, rising, fading, turnedAway) = (false, 0, 0, 0)
    }

    /// `power` is the root mean square of samples between -1 and 1.
    public mutating func add(power new: Float, seconds: Double) -> Sound {
        // Over a few hundredths of a second, so a click isn't a voice.
        power += (Double(new) * Double(new) - power) * min(1, seconds / 0.04)
        let loudness = 10 * log10(max(power, 1e-9))
        floor += loudness < floor ? (loudness - floor) * min(1, seconds * 5) : min(loudness - floor, seconds * 1.5)
        floor = min(max(floor, -65), -32)

        let limit = own.map { $0 - 10 } ?? before.flatMap { turnedAway < 1.2 ? $0 - 12 : nil } ?? -60
        if isOpen {
            if loudness > max(floor + 6, limit - 6) {
                fading = 0
                heard.append(loudness)
                return .speaking
            }
            fading += seconds
            guard fading > 0.45 else { return .fading }
            isOpen = false
            learn()
            return .nothing
        }
        guard loudness > max(floor + 11, limit) else {
            rising = 0
            if own == nil, loudness > floor + 11 { turnedAway += seconds }
            return .nothing
        }
        rising += seconds
        guard rising >= 0.06 else { return .nothing }
        (isOpen, rising, fading) = (true, 0, 0)
        heard = [loudness]
        return .speaking
    }

    private mutating func learn() {
        defer { heard = [] }
        // Too short to say anything about them.
        guard heard.count >= 10 else { return }
        let typical = heard.sorted()[heard.count * 3 / 4]
        guard let own else { self.own = typical; return }
        // Up faster than down, or a television would slowly become the user.
        self.own = own + (typical > own ? (typical - own) * 0.5 : max(typical - own, -1.5) * 0.5)
    }
}
