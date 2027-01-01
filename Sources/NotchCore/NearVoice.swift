import Foundation

/// Tells the user's voice from noise by its pitch, which `Voicing` finds, and from others in the room by how loud it is: someone two steps
/// away is much quieter at the microphone.
/// Anything that isn't the user's never gets as far as being turned into words.
public struct NearVoice: Sendable {
    public enum Sound: Equatable, Sendable {
        case nothing
        case speaking
        /// Between two words, or the end of one.
        case fading
        /// Somebody much closer began. What was heard until about a second ago was someone else.
        case nearer
    }

    /// The user's usual loudness, in decibels. Learned from what they say.
    public private(set) var own: Double?
    /// The longest `nearer` takes to notice.
    public static let notice = 1.2
    /// The same from the last time, before anything was said this time.
    private var before: Double?
    private var floor = -55.0, power = 0.0
    private var isOpen = false, rising = 0.0, fading = 0.0
    /// Loudness of the current utterance.
    private var heard: [Double] = []
    /// Seconds since there was a voice in it, and of voice since it last opened or closed.
    private var toneless = 1.0, toned = 0.0
    /// Seconds of speech that was taken for someone else's since the user last said anything.
    private var turnedAway = 0.0

    /// `usual` is how loud the user was at this microphone before, if that's known.
    public init(usual: Double? = nil) { before = usual }

    /// A new conversation. They may be sitting somewhere else now.
    public mutating func begin() {
        before = own ?? before
        own = nil
        heard = []
        (isOpen, rising, fading, turnedAway, toneless, toned) = (false, 0, 0, 0, 1, 0)
    }

    /// `power` is the root mean square of samples between -1 and 1.
    public mutating func add(power new: Float, seconds: Double, isVoiced: Bool = true) -> Sound {
        // Over a few hundredths of a second, so a click isn't a voice.
        power += (Double(new) * Double(new) - power) * min(1, seconds / 0.04)
        let loudness = 10 * log10(max(power, 1e-9))
        toneless = isVoiced ? 0 : toneless + seconds
        // Consonants and the gaps between words have no pitch, but a voice is never without one for long.
        let isVoice = toneless < 0.35
        // Noise is the room, and known as that within a second or two. A voice is only in it.
        floor += loudness < floor ? (loudness - floor) * min(1, seconds * 5) : min(loudness - floor, seconds * (isVoice ? 1.5 : 20))
        floor = min(max(floor, -65), -24)

        let limit = own.map { $0 - 10 } ?? before.flatMap { turnedAway < 1.2 ? $0 - 12 : nil } ?? -60
        if isOpen {
            if isVoice, loudness > max(floor + 4, limit - (own == nil ? 6 : 3)) {
                fading = 0
                heard.append(loudness)
                return isNearer(seconds) ? .nearer : .speaking
            }
            fading += seconds
            guard fading > 0.45 else { return .fading }
            (isOpen, turnedAway, toned) = (false, 0, 0)
            learn()
            return .nothing
        }
        toned = isVoice ? toned + (isVoiced ? seconds : 0) : 0
        guard isVoice, loudness > max(floor + 7, limit) else {
            rising = 0
            if isVoice, loudness > floor + 7 {
                turnedAway += seconds
                // Nobody gets shut out for good because something was once very loud, or the headset has slipped.
                if let own, turnedAway > 6 { self.own = own - seconds * 2 }
            }
            return .nothing
        }
        rising += seconds
        guard rising >= 0.06, toned >= 0.06 else { return .nothing }
        (isOpen, rising, fading) = (true, 0, 0)
        heard = [loudness]
        return .speaking
    }

    /// Others were talking already, and were taken for the user for as long as nobody else spoke.
    private mutating func isNearer(_ seconds: Double) -> Bool {
        let new = max(4, Int(0.6 / max(0.001, seconds)))
        guard own == nil, heard.count >= new * 2 else { return false }
        func typical(_ part: ArraySlice<Double>) -> Double { part.sorted()[part.count * 3 / 4] }
        let now = typical(heard.suffix(new)), then = typical(heard.dropLast(new))
        guard now > then + 11 else { return false }
        own = now
        heard.removeFirst(heard.count - new)
        return true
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
