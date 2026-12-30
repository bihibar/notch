import NotchCore
import SwiftUI

extension CallsModel.Step {
    var label: String {
        switch self {
        case .saving: return "Saving the transcript"
        case .voices: return "Finding out who said what"
        case .notes: return "Writing the notes"
        }
    }
}

/// What's being said on the call, as it's said.
@available(macOS 26.0, *)
struct CallPage: View {
    let model: AppModel
    @ObservedObject var calls: CallsModel
    @ObservedObject var live: LiveCall

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            if live.lines.isEmpty, live.mine.isEmpty, live.theirs.isEmpty {
                Text(calls.isTranscribing ? "Listening. What people say appears here." : "Nothing was said.")
                    .font(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity).frame(height: 56)
            } else { transcript }
        }
    }

    /// The last few lines. It's for a look during a call, and everything is in the notes afterwards.
    private static let height: CGFloat = 190
    /// About ten minutes.
    private static let shown = 80
    @State private var position = ScrollPosition(edge: .bottom)
    @State private var follows = true

    private var header: some View {
        HStack(spacing: 8) {
            CircleButton("Back", symbol: "chevron.left") { model.page = .home }
            switch calls.phase {
            case .transcribing(let app, let since):
                Text(app).font(.headline).lineLimit(1)
                TimelineView(ElapsedSchedule(since: since)) { context in
                    Text(Format.elapsed(context.date.timeIntervalSince(since))).font(.callout).monospacedDigit().foregroundStyle(.secondary)
                }
                Spacer()
                Button("Stop") { calls.stop() }
            case .writing:
                ShimmerText(calls.step.label).id(calls.step)
                Spacer()
            default: Spacer()
            }
        }
    }

    private var transcript: some View {
        ScrollView {
            // Not lazy: guessing the height of what's out of sight left the newest words below the edge.
            VStack(alignment: .leading, spacing: 4) {
                ForEach(live.lines.suffix(Self.shown)) { LineView(speaker: $0.speaker, text: $0.text, isMore: $0.isMore) }
                // Still being said.
                if !live.theirs.isEmpty { LineView(speaker: theirName, text: live.theirs, isMore: live.lines.last.map { $0.speaker == theirName } ?? false, isTentative: true) }
                if !live.mine.isEmpty {
                    LineView(speaker: nil, text: live.mine, isMore: live.theirs.isEmpty && live.lines.last.map { $0.speaker == nil } ?? false, isTentative: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 6)
            .padding(.horizontal, PanelSection.padding)
        }
        .defaultScrollAnchor(.bottom)
        .defaultScrollAnchor(.top, for: .alignment)
        .scrollPosition($position)
        // Follows along, unless the user has scrolled up to read.
        .onScrollPhaseChange { _, phase, context in
            guard phase == .idle else { return }
            let view = context.geometry
            follows = view.contentOffset.y + view.containerSize.height >= view.contentSize.height - 24
        }
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentSize.height } action: { _, _ in
            if follows { withAnimation(.smooth(duration: 0.2)) { position.scrollTo(edge: .bottom) } }
        }
        .scrollIndicators(.never)
        .frame(height: Self.height)
        .mask {
            VStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 18)
                Color.black
            }
        }
    }

    /// Who it is isn't known until the words are, so it's most likely whoever was talking.
    private var theirName: String { live.lines.last { $0.speaker != nil }?.speaker ?? CallTranscript.other }

    private struct LineView: View {
        let speaker: String?
        let text: String
        let isMore: Bool
        var isTentative = false

        var body: some View {
            VStack(alignment: .leading, spacing: 2) {
                if !isMore {
                    Text(speaker ?? "You").font(.callout.weight(.semibold)).foregroundStyle(speaker == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(CallColor.others))
                        .padding(.top, 8)
                }
                Text(text).font(.body).lineSpacing(2).opacity(isTentative ? 0.65 : 1)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
        }
    }
}
