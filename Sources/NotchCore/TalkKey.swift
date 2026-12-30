import Foundation

/// One key to dictate with: hold it and let go to finish, or press it twice to keep going and once more to finish.
public struct TalkKey {
    public enum Action: Equatable, Sendable {
        case start
        /// Stop, and use what was said.
        case finish
        /// Stop, and forget it: it was only a tap, or part of a shortcut.
        case cancel
    }

    private enum State: Equatable {
        case idle
        case held(since: TimeInterval)
        /// Let go after a tap. A second press within a moment keeps it on.
        case tapped(at: TimeInterval)
        case locked
        /// The press that ended it, until it's let go.
        case ending
    }

    /// Shorter than this is a tap.
    static let tap = 0.3
    /// The second press has to come this soon.
    public static let pause = 0.35
    private var state = State.idle

    public init() {}

    /// Held, or on until the next press.
    public var isOn: Bool { if case .held = state { return true } else { return isLocked } }

    /// Dictation goes on without the key being held.
    public var isLocked: Bool { state == .locked }

    public mutating func press(at time: TimeInterval) -> Action? {
        switch state {
        case .idle:
            state = .held(since: time)
            return .start
        case .tapped(let last):
            guard time - last <= Self.pause else { state = .held(since: time); return .start }
            state = .locked
            return nil
        case .locked:
            state = .ending
            return .finish
        case .held, .ending: return nil
        }
    }

    public mutating func release(at time: TimeInterval) -> Action? {
        switch state {
        case .held(let since):
            if time - since < Self.tap { state = .tapped(at: time); return nil }
            state = .idle
            return .finish
        case .ending:
            state = .idle
            return nil
        case .idle, .tapped, .locked: return nil
        }
    }

    /// Call `pause` after a release: a lone tap is over then.
    public mutating func settle(at time: TimeInterval) -> Action? {
        guard case .tapped(let last) = state, time - last >= Self.pause else { return nil }
        state = .idle
        return .cancel
    }

    /// Another key went down. With the key held, that's a shortcut such as Fn-Delete, not dictation.
    public mutating func otherKey() -> Action? {
        guard case .held = state else { return nil }
        state = .ending
        return .cancel
    }

    /// Ended some other way, such as Escape. A key that's still down has to come up first.
    public mutating func reset(unlessDown: Bool = false) {
        if unlessDown, state == .ending { return }
        if unlessDown, case .held = state { state = .ending } else { state = .idle }
    }
}

/// What was said, as it's typed.
public enum DictatedText {
    public static func clean(_ text: String) -> String { text.split(whereSeparator: \.isWhitespace).joined(separator: " ") }

    /// With a space when it goes on after a word or a sentence.
    public static func joined(_ text: String, after last: Character?) -> String {
        guard let last, !last.isWhitespace, !"([{“‘\"'/@#-".contains(last), text.first?.isPunctuation == false else { return text }
        return " " + text
    }
}

/// Sound as a file: one channel of 16-bit samples, 16,000 a second.
public enum WaveFile {
    public static func data(_ samples: Data) -> Data {
        func number<T: FixedWidthInteger>(_ value: T) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }
        var file = Data("RIFF".utf8) + number(UInt32(36 + samples.count)) + Data("WAVEfmt ".utf8)
        file += number(UInt32(16)) + number(UInt16(1)) + number(UInt16(1)) + number(UInt32(16000)) + number(UInt32(32000)) + number(UInt16(2)) + number(UInt16(16))
        return file + Data("data".utf8) + number(UInt32(samples.count)) + samples
    }
}
