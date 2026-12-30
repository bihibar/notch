import NotchCore
import SwiftUI

/// What's being said on the call, as it's said.
@available(macOS 26.0, *)
struct CallPage: View {
    let model: AppModel
    @ObservedObject var calls: CallsModel
    @ObservedObject var live: LiveCall

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            if live.lines.isEmpty, live.mine.isEmpty, live.theirs.isEmpty {
                Text(calls.isTranscribing ? "Listening. What people say appears here." : "Nothing was said.")
                    .font(.body).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity).frame(height: Self.height)
            } else { transcript }
        }
    }

    private static let height: CGFloat = 380

    private var header: some View {
        HStack(spacing: 8) {
            CircleButton("Back", symbol: "chevron.left") { model.page = .home }
            switch calls.phase {
            case .transcribing(let app, let since):
                Image(systemName: "record.circle").foregroundStyle(.red).accessibilityLabel("Transcribing")
                Text(app).font(.headline).lineLimit(1)
                TimelineView(.periodic(from: since, by: 1)) { context in
                    Text(Format.elapsed(context.date.timeIntervalSince(since))).monospacedDigit().foregroundStyle(.secondary)
                }
                Spacer()
                CircleButton(calls.isKept ? "Let it close" : "Keep it open", symbol: calls.isKept ? "pin.fill" : "pin") { calls.isKept.toggle() }
                Button("Stop") { calls.stop() }
            case .writing:
                ShimmerText("Writing up the call")
                Spacer()
            default: Spacer()
            }
        }
    }

    private var transcript: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 4) {
                ForEach(live.lines) { LineView(speaker: $0.speaker, text: $0.text, isMore: $0.isMore) }
                // Still being said.
                if !live.theirs.isEmpty { LineView(speaker: theirName, text: live.theirs, isMore: live.lines.last.map { $0.speaker == theirName } ?? false, isTentative: true) }
                if !live.mine.isEmpty {
                    LineView(speaker: nil, text: live.mine, isMore: live.theirs.isEmpty && live.lines.last.map { $0.speaker == nil } ?? false, isTentative: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 6)
        }
        // Follows along, unless the user has scrolled up to read.
        .defaultScrollAnchor(.bottom)
        .defaultScrollAnchor(.top, for: .alignment)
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
                        .padding(.top, 10)
                }
                Text(text).font(.title3).lineSpacing(2).opacity(isTentative ? 0.65 : 1)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
        }
    }
}
