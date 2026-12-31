import NotchCore
import SwiftUI

/// Something that's playing: its name, who and where it's from, and the two buttons that matter.
struct MediaRow: View {
    let row: MediaModel.Row
    let media: MediaModel

    var body: some View {
        HStack(spacing: 0) {
            Button { media.open(row) } label: {
                ListRow(title: row.title, detail: row.detail) {
                    if row.art == nil, let path = row.app.flatMap({ NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0)?.path }) {
                        Image(nsImage: AppIcon.image(path)).resizable().interpolation(.high).accessibilityHidden(true)
                    } else { MediaArt(image: row.art, side: 26, radius: 6) }
                } trailing: {
                    // macOS lets only one of several be controlled, so the others say how they are and lead to where they play.
                    if row.player == nil { Melting(row.isPlaying, alignment: .trailing) { if row.isPlaying { SoundBars().frame(width: 14).accessibilityLabel("Playing") } else { Text("Paused").font(.callout).foregroundStyle(.secondary) } } }
                }
            }
            .buttonStyle(ListButton())
            .help("Show where it's playing")
            if let player = row.player {
                button(row.isPlaying ? "Pause" : "Play", row.isPlaying ? "pause.fill" : "play.fill") { media.send(.toggle, to: player) }
                button("Next", "forward.fill") { media.send(.next, to: player) }
            }
        }
        // The last symbol is right above the microphone.
        .padding(.trailing, row.player == nil ? 0 : PanelColumns.symbol - 16)
    }

    private func button(_ title: String, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            MeltingSymbol(symbol).font(.system(size: 15)).frame(width: 32, height: 32).contentShape(Rectangle())
        }
        .buttonStyle(MediaButton())
        .accessibilityLabel(title)
        .help(title)
    }
}

/// Plain symbols that give a little when pressed.
private struct MediaButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.white)
            .scaleEffect(configuration.isPressed ? 0.88 : 1)
            .opacity(configuration.isPressed ? 0.6 : 1)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

/// One group on the panel, set apart from the others.
struct PanelSection: ViewModifier {
    static let padding: CGFloat = 12
    /// Less for lists, whose rows bring their own.
    var vertical = Self.padding

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        content.padding(.horizontal, Self.padding).padding(.vertical, vertical).frame(maxWidth: .infinity, alignment: .leading).background(.white.opacity(0.07), in: shape).clipShape(shape)
    }
}

/// What a group is about, above it.
struct SectionTitle: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).accessibilityAddTraits(.isHeader)
    }
}

struct MediaArt: View {
    let image: NSImage?
    let side: CGFloat
    let radius: CGFloat

    var body: some View {
        Melting(image.map(ObjectIdentifier.init), scale: 1) {
            if let image { Image(nsImage: image).resizable().interpolation(.high).scaledToFill() }
            else { Color.white.opacity(0.12).overlay(Image(systemName: "music.note").font(.system(size: side * 0.4)).foregroundStyle(.secondary)) }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .accessibilityHidden(true)
    }
}

/// Bars that move while something plays. Like the dots, Core Animation runs them without waking the app.
struct SoundBars: NSViewRepresentable {
    var isPlaying = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeNSView(context: Context) -> BarsView { BarsView() }
    func updateNSView(_ view: BarsView, context: Context) { view.isPlaying = isPlaying; view.isAnimated = !reduceMotion && isPlaying }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: BarsView, context: Context) -> CGSize? { BarsView.size }
}

final class BarsView: NSView {
    private static let width: CGFloat = 2.5, gap: CGFloat = 2
    /// Each bar's heights over one round, and how long that takes. Different lengths, so it doesn't look like a loop.
    private static let moves: [(heights: [CGFloat], duration: Double)] = [
        ([0.35, 0.8, 0.5, 0.95, 0.35], 1.1), ([0.7, 0.35, 1, 0.55, 0.7], 0.9), ([0.5, 0.9, 0.4, 0.75, 0.5], 1.3), ([0.8, 0.4, 0.65, 0.3, 0.8], 1),
    ]
    static let size = CGSize(width: width * 4 + gap * 3, height: 12)

    private let bars = moves.indices.map { index in
        let bar = CALayer()
        bar.bounds = CGRect(x: 0, y: 0, width: width, height: size.height)
        bar.position = CGPoint(x: CGFloat(index) * (width + gap) + width / 2, y: size.height / 2)
        bar.cornerRadius = width / 2
        bar.backgroundColor = .white
        bar.setAffineTransform(CGAffineTransform(scaleX: 1, y: moves[index].heights[0]))
        return bar
    }

    /// Paused, the bars lie down where they are.
    var isPlaying = true {
        didSet {
            guard isPlaying != oldValue else { return }
            for (bar, move) in zip(bars, Self.moves) { bar.setAffineTransform(CGAffineTransform(scaleX: 1, y: isPlaying ? move.heights[0] : 0.25)) }
        }
    }
    var isAnimated = false {
        didSet { if isAnimated != oldValue { animate() } }
    }

    init() {
        super.init(frame: CGRect(origin: .zero, size: Self.size))
        wantsLayer = true
        bars.forEach { layer?.addSublayer($0) }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    private func animate() {
        for (bar, move) in zip(bars, Self.moves) {
            bar.removeAllAnimations()
            guard isAnimated else { continue }
            let bounce = CAKeyframeAnimation(keyPath: "transform.scale.y")
            bounce.values = move.heights
            bounce.duration = move.duration
            bounce.repeatCount = .infinity
            bounce.calculationMode = .cubic
            bounce.isRemovedOnCompletion = false
            bounce.preferredFrameRateRange = CAFrameRateRange(minimum: 8, maximum: 24, preferred: 20)
            bar.add(bounce, forKey: "bounce")
        }
    }
}
