import AVFoundation
import Combine
import NotchCore
import SwiftUI

/// Who's speaking on the call right now. Says nothing while nobody is.
final class CallVoice: ObservableObject, @unchecked Sendable {
    /// Only on the main thread.
    @Published private(set) var voice = CallLevels.Voice.quiet

    private let lock = NSLock()
    private var levels = CallLevels()
    private var last = CallLevels.Voice.quiet, lastChange = 0.0

    /// From either side's own queue.
    func add(_ sound: AVAudioPCMBuffer, isUser: Bool) {
        guard let samples = sound.floatChannelData?[0], sound.frameLength > 0 else { return }
        var sum: Float = 0
        for index in 0..<Int(sound.frameLength) { sum += samples[index] * samples[index] }
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock()
        defer { lock.unlock() }
        let voice = levels.add(power: (sum / Float(sound.frameLength)).squareRoot(), seconds: Double(sound.frameLength) / 16000, isUser: isUser, at: now)
        // The other side arrives a hundred times a second. Ten is plenty to look alive.
        guard voice != last, now - lastChange > 0.09 else { return }
        (last, lastChange) = (voice, now)
        DispatchQueue.main.async { self.voice = voice }
    }

    /// For pictures of the interface.
    func show(_ voice: CallLevels.Voice) { self.voice = voice }
}

/// Bars that move with whoever is speaking: white for the user, blue for anyone else, as in the transcript. Dots while it's quiet.
struct VoiceWaves: NSViewRepresentable {
    let voice: CallVoice
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeNSView(context: Context) -> WavesView { WavesView(voice) }
    func updateNSView(_ view: WavesView, context: Context) { view.isStill = reduceMotion }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: WavesView, context: Context) -> CGSize? { WavesView.size }
}

final class WavesView: NSView {
    private static let width: CGFloat = 2.5, gap: CGFloat = 2
    /// The middle moves most.
    private static let shares: [CGFloat] = [0.5, 0.85, 1, 0.75, 0.45]
    static let size = CGSize(width: width * 5 + gap * 4, height: 16)
    private static let others = NSColor(CallColor.others).cgColor

    private let bars = shares.indices.map { index in
        let bar = CALayer()
        bar.bounds = CGRect(x: 0, y: 0, width: width, height: width)
        bar.position = CGPoint(x: CGFloat(index) * (width + gap) + width / 2, y: size.height / 2)
        bar.cornerRadius = width / 2
        bar.backgroundColor = .white
        bar.opacity = 0.45
        return bar
    }
    private var changes: AnyCancellable?
    var isStill = false

    init(_ voice: CallVoice) {
        super.init(frame: CGRect(origin: .zero, size: Self.size))
        wantsLayer = true
        bars.forEach { layer?.addSublayer($0) }
        changes = voice.$voice.sink { [weak self] in self?.show($0) }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    private func show(_ voice: CallLevels.Voice) {
        let isQuiet = voice.level == 0
        CATransaction.begin()
        // Up with the voice, and down a little slower.
        CATransaction.setAnimationDuration(isQuiet ? 0.3 : 0.12)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        for (bar, share) in zip(bars, Self.shares) {
            // Uneven every time, or it would look like one thing growing and shrinking.
            let level = isQuiet ? 0 : isStill ? 0.6 : max(0.25, voice.level) * share * .random(in: 0.7...1.1)
            bar.bounds.size.height = Self.width + (Self.size.height - Self.width) * min(level, 1)
            bar.backgroundColor = isQuiet || voice.isUser ? .white : Self.others
            bar.opacity = isQuiet ? 0.45 : 1
        }
        CATransaction.commit()
    }
}
