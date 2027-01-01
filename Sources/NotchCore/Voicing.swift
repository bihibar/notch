import Foundation

/// Tells a voice from noise by its pitch: the sound of a voice repeats itself 70 to 400 times a second, and that of a fan, traffic,
/// a keyboard or wind doesn't. How loud it is doesn't matter.
public struct Voicing: Sendable {
    /// A quarter of the samples are enough for that, and take a sixteenth of the work.
    private static let step = 4, window = 120, lags = 10...57
    private var recent = [Float](repeating: 0, count: 177)
    private var low: (Float, Float) = (0, 0)
    private var sum: Float = 0, count = 0
    /// Samples since the last look.
    private var new = 0
    private var wasVoiced = false

    public init() {}

    /// Sound at 16,000 samples a second. Whether there's a voice in the latest of it.
    public mutating func add(_ samples: UnsafeBufferPointer<Float>) -> Bool {
        var fresh: [Float] = []
        fresh.reserveCapacity(samples.count / Self.step + 1)
        for sample in samples {
            // Without the lowest part, where mains hum and rumble are.
            low.0 += (sample - low.0) * 0.045
            let first = sample - low.0
            low.1 += (first - low.1) * 0.045
            sum += first - low.1
            count += 1
            if count == Self.step { fresh.append(sum / Float(Self.step)); (sum, count) = (0, 0) }
        }
        recent.append(contentsOf: fresh)
        if recent.count > 177 { recent.removeFirst(recent.count - 177) }
        new += fresh.count
        guard new >= 40 else { return wasVoiced }
        new = 0
        wasVoiced = repeats > 0.6
        return wasVoiced
    }

    /// How much the last thirtieth of a second looks like what came a little before it, from 0 to 1.
    private var repeats: Float {
        recent.withUnsafeBufferPointer { all in
            let start = all.count - Self.window
            var own: Float = 0
            for i in start..<all.count { own += all[i] * all[i] }
            guard own > 1e-7 else { return 0 }
            var best: Float = 0
            for lag in Self.lags {
                var both: Float = 0, other: Float = 0
                for i in start..<all.count { both += all[i] * all[i - lag]; other += all[i - lag] * all[i - lag] }
                best = max(best, both / (own * other + 1e-20).squareRoot())
            }
            return best
        }
    }
}

/// Which microphone to listen with.
public enum MicrophoneChoice {
    public struct Device: Equatable, Sendable {
        public var id: UInt32
        public var isBluetooth: Bool
        public init(id: UInt32, isBluetooth: Bool) { (self.id, self.isBluetooth) = (id, isBluetooth) }
    }

    /// The best first. Bluetooth headphones can't play well and listen at once: using their microphone turns everything they play into a
    /// phone call, with a silence on the way there and back. The Mac's own hears better anyway, unless the lid is closed over it.
    public static func order(standard: Device?, builtIn: UInt32?, isLidOpen: Bool) -> [UInt32] {
        guard let standard else { return builtIn.map { [$0] } ?? [] }
        guard let builtIn, builtIn != standard.id else { return [standard.id] }
        if !isLidOpen { return [standard.id] }
        return standard.isBluetooth ? [builtIn, standard.id] : [standard.id, builtIn]
    }
}
