import XCTest
@testable import NotchCore

final class VoicingTests: XCTestCase {
    /// Seconds of sound in which a voice was found, out of all of it.
    private func share(_ seconds: Double, _ sound: (Int) -> Float) -> Double {
        var voicing = Voicing(), voiced = 0, all = 0
        let samples: [Float] = (0..<Int(seconds * 16000)).map(sound)
        for start in stride(from: 0, to: samples.count - 511, by: 512) {
            let part: [Float] = Array(samples[start..<(start + 512)])
            if part.withUnsafeBufferPointer({ voicing.add($0) }) { voiced += 1 }
            all += 1
        }
        return Double(voiced) / Double(all)
    }

    private func noise() -> () -> Float {
        var seed: UInt64 = 42
        return {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Float(Int32(truncatingIfNeeded: seed >> 32)) / Float(Int32.max)
        }
    }

    func testAVoiceHasPitchAndNoiseHasnt() {
        // A low voice and a high one: short pulses that ring, as from a throat and a mouth.
        for pitch in [95.0, 210.0] {
            let voice: (Int) -> Float = { i in
                let since: Double = (Double(i) / 16000 * pitch).truncatingRemainder(dividingBy: 1) / pitch
                return Float(0.1 * exp(-since * 300) * sin(2 * Double.pi * 600 * since))
            }
            XCTAssertGreaterThan(share(1, voice), 0.85)
            let random = noise()
            XCTAssertGreaterThan(share(1) { i in voice(i) + random() * 0.01 }, 0.8)
        }
        let hiss = noise()
        XCTAssertEqual(share(3) { _ in hiss() * 0.2 }, 0)
        // A fan is mostly low, with the hum of the mains.
        let air = noise()
        var low: Float = 0
        XCTAssertLessThan(share(3) { i in
            low += (air() - low) * 0.08
            return low * 0.3 + 0.02 * Float(sin(2 * Double.pi * 50 * Double(i) / 16000))
        }, 0.05)
        XCTAssertEqual(share(1) { _ in 0 }, 0)
    }

    func testNoiseIsNeverTheUserAndDoesntKeepThemTalking() {
        var voice = NearVoice()
        voice.begin()
        // Loud noise that comes at once.
        for _ in 0..<100 { XCTAssertEqual(voice.add(power: 0.03, seconds: 0.032, isVoiced: false), .nothing) }
        // Somebody speaks over it, then stops while it goes on.
        var heard = 0
        for _ in 0..<30 where voice.add(power: 0.12, seconds: 0.032, isVoiced: true) == .speaking { heard += 1 }
        XCTAssertGreaterThan(heard, 24)
        var last = NearVoice.Sound.speaking
        for _ in 0..<30 { last = voice.add(power: 0.03, seconds: 0.032, isVoiced: false) }
        XCTAssertEqual(last, .nothing)
    }

    func testOneLoudMomentDoesntShutTheUserOut() {
        var voice = NearVoice()
        voice.begin()
        func speak(_ power: Float, _ seconds: Double) -> Double {
            var open = 0.0
            for _ in 0..<Int(seconds / 0.032) where voice.add(power: power, seconds: 0.032, isVoiced: true) == .speaking { open += 0.032 }
            for _ in 0..<40 { _ = voice.add(power: 0.0006, seconds: 0.032, isVoiced: false) }
            return open
        }
        XCTAssertGreaterThan(speak(0.6, 1), 0.7)
        XCTAssertEqual(speak(0.05, 2), 0)
        var heard = 0.0
        for _ in 0..<12 where heard == 0 { heard = speak(0.05, 1.5) }
        XCTAssertGreaterThan(heard, 0)
    }

    func testSomeoneCloserTakesOver() {
        var voice = NearVoice()
        var sounds: [NearVoice.Sound] = []
        // People across the room, already talking.
        for i in 0..<90 { sounds.append(voice.add(power: i % 2 == 0 ? 0.005 : 0.004, seconds: 0.032, isVoiced: true)) }
        XCTAssertFalse(sounds.contains(.nearer))
        sounds = []
        for _ in 0..<60 { sounds.append(voice.add(power: 0.05, seconds: 0.032, isVoiced: true)) }
        XCTAssertEqual(sounds.filter { $0 == .nearer }.count, 1)
        // Found within the time that's kept.
        XCTAssertLessThan(Double(sounds.firstIndex(of: .nearer) ?? 99) * 0.032, NearVoice.notice)
        // And they go on, but it's over.
        var last = NearVoice.Sound.speaking
        for _ in 0..<30 { last = voice.add(power: 0.005, seconds: 0.032, isVoiced: true) }
        XCTAssertEqual(last, .nothing)
    }

    func testNoiseDuringADictationIsAPause() {
        var pace = DictationPace()
        for _ in 0..<20 { _ = pace.add(power: 0.1, seconds: 0.032, isVoiced: true) }
        let spoken = pace.spoken
        var isPause = false
        for _ in 0..<30 { isPause = pace.add(power: 0.08, seconds: 0.032, isVoiced: false) || isPause }
        XCTAssertTrue(isPause)
        XCTAssertLessThan(pace.spoken - spoken, 0.4)
    }

    func testBluetoothHeadphonesKeepPlaying() {
        let headphones = MicrophoneChoice.Device(id: 7, isBluetooth: true), cable = MicrophoneChoice.Device(id: 8, isBluetooth: false)
        XCTAssertEqual(MicrophoneChoice.order(standard: headphones, builtIn: 1, isLidOpen: true), [1, 7])
        // Closed, the Mac's own hears nothing. And a Mac mini has none.
        XCTAssertEqual(MicrophoneChoice.order(standard: headphones, builtIn: 1, isLidOpen: false), [7])
        XCTAssertEqual(MicrophoneChoice.order(standard: headphones, builtIn: nil, isLidOpen: true), [7])
        // One with a cable was chosen on purpose, and harms nothing.
        XCTAssertEqual(MicrophoneChoice.order(standard: cable, builtIn: 1, isLidOpen: true), [8, 1])
        XCTAssertEqual(MicrophoneChoice.order(standard: .init(id: 1, isBluetooth: false), builtIn: 1, isLidOpen: true), [1])
        XCTAssertEqual(MicrophoneChoice.order(standard: nil, builtIn: 1, isLidOpen: true), [1])
        XCTAssertEqual(MicrophoneChoice.order(standard: nil, builtIn: nil, isLidOpen: true), [])
    }
}
