import NotchCore
import SwiftUI
import UniformTypeIdentifiers

/// What's in the panel. `PanelShell` draws the glass behind it and uncovers it.
struct PanelContent: View {
    static let width: CGFloat = 380
    /// Around everything. Text in cards and fields starts `PanelSection.padding` further in, so it all lines up.
    static let margin: CGFloat = 16
    /// For past calls. Nothing is wider.
    static let readingWidth: CGFloat = 500

    let model: AppModel
    let assistant: AssistantModel
    let calls: CallsModel
    /// Another page took the place of the last one.
    let onPage: () -> Void
    let onSize: (CGSize) -> Void
    /// A picture is held over it.
    @State private var isTargeted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Not stacked: while one page replaces another, the panel would be as tall as both.
            Frozen(!model.isExpanded) { Pages {
                let page = model.page, visit = model.visits
                if assistant.isOpen {
                    AskView(assistant: assistant)
                } else {
                Kept(visit: visit, isShown: page == .home) { HomeView(model: model, calls: calls) }
                Kept(visit: visit, isShown: page == .conductor) { ConductorPage(model: model) }
                Kept(visit: visit, isShown: page == .settings) { SettingsPage(model: model, calls: calls, isShown: page == .settings) }
                if #available(macOS 26.0, *), page == .call, let live = calls.live as? LiveCall { CallPage(model: model, calls: calls, live: live) }
                if page == .calls { CallsPage(model: model, calls: calls) }
                if page == .chat, let chat = model.chat { ChatPage(model: model, chat: chat) }
                }
            } }
            .equatable()
        }
        .padding(EdgeInsets(top: 8, leading: Self.margin, bottom: Self.margin, trailing: Self.margin))
        .glassButtons()
        .contentShape(Rectangle())
        .onDrop(of: [.fileURL, .image], isTargeted: $isTargeted, perform: drop)
        .overlay {
            if isTargeted { RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(.white.opacity(0.7), lineWidth: 2).padding(8).allowsHitTesting(false) }
        }
        .frame(width: model.pageWidth)
        .fixedSize()
        .onGeometryChange(for: CGSize.self) { $0.size } action: { onSize($0) }
        // The hardware it grows out of is black, so its content is always light on dark.
        .environment(\.colorScheme, .dark)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onChange(of: model.page) { onPage() }
        .onChange(of: model.note) { onPage() }
        .onChange(of: assistant.isOpen) { onPage() }
        .onChange(of: assistant.isHearing) { if assistant.isOpen { onPage() } }
    }

    /// Pictures dragged onto the notch go into the conversation.
    private func drop(_ providers: [NSItemProvider]) -> Bool {
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    guard let picture = url.flatMap(Picture.init(file:)) else { return }
                    DispatchQueue.main.async { assistant.attach([picture]) }
                }
            } else {
                _ = provider.loadDataRepresentation(for: .image) { data, _ in
                    guard let picture = data.flatMap(Picture.init(data:)) else { return }
                    DispatchQueue.main.async { assistant.attach([picture]) }
                }
            }
        }
        return !providers.isEmpty
    }
}

/// A page that's made when it's first needed and stays for a while, since showing it again is many times faster than making it again.
struct Kept<Content: View>: View {
    /// How often the panel has been opened. Pages stay only until it closes, or each opening would have to bring all of them along.
    let visit: Int
    let isShown: Bool
    @ViewBuilder let content: () -> Content
    @State private var made = -1

    var body: some View {
        Group { if isShown || made == visit { content() } }
            .opacity(isShown ? 1 : 0)
            .allowsHitTesting(isShown)
            .accessibilityHidden(!isShown)
            .layoutValue(key: Pages.IsShown.self, value: isShown)
            .onChange(of: isShown ? visit : nil, initial: true) { if isShown { made = visit } }
    }
}

/// Pages in the same place, only as tall as the one that's shown.
struct Pages: Layout {
    struct IsShown: LayoutValueKey { static let defaultValue = true }

    /// The last size, for a moment between two pages.
    func makeCache(subviews: Subviews) -> CGSize { .zero }
    func updateCache(_ cache: inout CGSize, subviews: Subviews) {}

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout CGSize) -> CGSize {
        if let page = subviews.last(where: { $0[IsShown.self] }) { cache = page.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil)) }
        return cache
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout CGSize) {
        for page in subviews { page.place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: nil)) }
    }
}

/// Holds on to what it shows, so a panel that's closing doesn't change on its way out.
private struct Frozen<Content: View>: View, Equatable {
    let isFrozen: Bool
    let content: Content

    init(_ isFrozen: Bool, @ViewBuilder content: () -> Content) {
        self.isFrozen = isFrozen
        self.content = content()
    }

    var body: some View { content }
    static func == (old: Self, new: Self) -> Bool { new.isFrozen }
}

/// Square against the top edge with small outward curves, rounded at the bottom, like the notch itself.
struct NotchShape: Shape {
    static let flare: CGFloat = 8
    static let openRadius: CGFloat = 28
    static let closedRadius: CGFloat = 10
    var bottomRadius: CGFloat

    var animatableData: CGFloat {
        get { bottomRadius }
        set { bottomRadius = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let flare = Self.flare, left = rect.minX + flare, right = rect.maxX - flare
        let radius = max(0, min(bottomRadius, rect.height - flare, (right - left) / 2))
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addArc(tangent1End: CGPoint(x: right, y: rect.minY), tangent2End: CGPoint(x: right, y: rect.maxY), radius: flare)
        path.addArc(tangent1End: CGPoint(x: right, y: rect.maxY), tangent2End: CGPoint(x: left, y: rect.maxY), radius: radius)
        path.addArc(tangent1End: CGPoint(x: left, y: rect.maxY), tangent2End: CGPoint(x: left, y: rect.minY), radius: radius)
        path.addArc(tangent1End: CGPoint(x: left, y: rect.minY), tangent2End: CGPoint(x: rect.minX, y: rect.minY), radius: flare)
        path.closeSubpath()
        return path
    }
}

/// One side of the notch: agents, a call, a running timer, or music.
struct WingView: View {
    enum Side { case left, right }

    let model: AppModel
    let side: Side

    var body: some View {
        Group {
            switch (model.bar, side) {
            case (.agents(let state, let count, let besideMusic), .left):
                // The count moves over to the dots while something plays.
                HStack(spacing: 5) {
                    StateIcon(state: state)
                    if besideMusic { number(count) }
                }
            case (.agents(_, let count, let besideMusic), .right):
                if besideMusic { SoundBars() } else { number(count) }
            case (.timer, .left): Image(systemName: "timer").foregroundStyle(.orange).accessibilityHidden(true)
            case (.timer(let timer), .right):
                TimelineView(.periodic(from: timer.end, by: 1)) { context in
                    Text(timer.remaining(at: context.date)).foregroundStyle(.orange)
                }
            case (.call(let since), .left):
                Image(systemName: since == nil ? "phone.fill" : "record.circle").foregroundStyle(since == nil ? .green : .red)
                    .accessibilityLabel(since == nil ? "On a call" : "Transcribing a call")
            case (.call(let since), .right): if since != nil { VoiceWaves(voice: model.calls.voice).accessibilityHidden(true) }
            case (.callProblem, .left): Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).accessibilityLabel("The call isn't being transcribed")
            case (.callProblem, .right): EmptyView()
            case (.callNotes(let step), .left): StepRing(step: step).frame(width: 14, height: 14)
            case (.callNotes, .right): ShimmerText("Writing", font: .systemFont(ofSize: 12, weight: .medium)).accessibilityLabel("Writing up the call")
            case (.callReady, .left): Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityHidden(true)
            case (.callReady, .right): Text("Ready").accessibilityLabel("Call notes are ready")
            case (.media, .left): MediaArt(image: model.media.art, side: 20, radius: 5)
            case (.media, .right): SoundBars().accessibilityElement().accessibilityLabel("Playing \(model.media.track?.title ?? "")")
            case (nil, _): EmptyView()
            }
        }
        .monospacedDigit()
        .font(.callout.weight(.medium))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .environment(\.colorScheme, .dark)
    }

    private func number(_ count: Int) -> some View {
        Text("\(count)").foregroundStyle(.secondary).accessibilityLabel("\(count) active agents")
    }
}

/// Fills as a call is written up.
struct StepRing: View {
    let step: CallsModel.Step

    var body: some View {
        let done = [0.12, 0.4, 0.75][step.rawValue]
        Circle().stroke(.white.opacity(0.25), lineWidth: 2.5)
            .overlay { Circle().trim(from: 0, to: done).stroke(.white, style: StrokeStyle(lineWidth: 2.5, lineCap: .round)).rotationEffect(.degrees(-90)) }
            .animation(.smooth(duration: 0.6), value: done)
            .accessibilityHidden(true)
    }
}

/// Seconds for the first minute, then minutes: what's shown doesn't change more often.
struct ElapsedSchedule: TimelineSchedule {
    let since: Date

    func entries(from start: Date, mode: TimelineScheduleMode) -> AnyIterator<Date> {
        var next = start
        return AnyIterator {
            let now = next, gone = now.timeIntervalSince(since), step: Double = gone < 60 ? 1 : 60
            next = since.addingTimeInterval((floor(gone / step) + 1) * step)
            if next <= now { next = now.addingTimeInterval(step) }
            return now
        }
    }
}

struct TimerRow: View {
    let timer: Countdown
    let cancel: (Countdown) -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: timer.alarm == nil ? "timer" : "alarm").foregroundStyle(.orange).frame(width: 20).accessibilityHidden(true)
            Text(timer.label).font(.headline).lineLimit(1)
            Spacer()
            if let alarm = timer.alarm {
                let time = Alarm.describe(timer.end)
                Text(alarm.repeats.map { "\(time), \($0)" } ?? time).monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
            } else {
                TimelineView(.periodic(from: timer.end, by: 1)) { context in
                    Text(timer.remaining(at: context.date)).monospacedDigit().foregroundStyle(.secondary)
                }
            }
            Button { cancel(timer) } label: { Image(systemName: "xmark.circle.fill").font(.title3).frame(width: 28, height: 28).contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .padding(.trailing, -6)
                .foregroundStyle(.secondary)
                .accessibilityLabel("Cancel \(timer.label)")
                .help("Cancel")
        }
    }
}

struct SessionRow: View {
    let session: AgentSession

    var body: some View {
        HStack(spacing: 10) {
            StateIcon(state: session.state).frame(width: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text(session.name).font(.headline)
                Text(session.detail).font(.subheadline).foregroundStyle(.secondary)
            }
            .lineLimit(1)
            Spacer(minLength: 8)
            TimelineView(ElapsedSchedule(since: session.since)) { context in
                Text(Format.elapsed(context.date.timeIntervalSince(session.since)))
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// One that isn't doing anything. Its name and how long are all there is to say.
struct IdleSessionRow: View {
    let session: AgentSession

    var body: some View {
        HStack(spacing: 10) {
            StateIcon(state: session.state).frame(width: 20)
            Text(session.name).lineLimit(1)
            Spacer(minLength: 8)
            TimelineView(ElapsedSchedule(since: session.since)) { context in
                Text(Format.elapsed(context.date.timeIntervalSince(session.since))).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
            }
        }
        .frame(minHeight: 20)
        .accessibilityElement(children: .combine)
    }
}

/// Circles of one size, so a list of them lines up. Each state has its own symbol, so color is never the only cue.
struct StateIcon: View {
    let state: AgentState

    var body: some View {
        Group {
            if state == .working {
                WorkingDots().accessibilityElement()
            } else {
                Image(systemName: symbol).font(.system(size: 14, weight: .medium)).foregroundStyle(color)
            }
        }
        .accessibilityLabel(label)
    }

    private var symbol: String {
        switch state {
        case .idle: return "circle"
        case .working: return "circle.dotted"
        case .needsYou: return "questionmark.circle.fill"
        case .done: return "checkmark.circle.fill"
        case .failed: return "exclamationmark.circle.fill"
        }
    }

    private var color: Color {
        switch state {
        case .idle: return .secondary
        case .working: return .primary
        case .needsYou: return .orange
        case .done: return .green
        case .failed: return .red
        }
    }

    private var label: String {
        switch state {
        case .idle: return "Idle"
        case .working: return "Working"
        case .needsYou: return "Needs you"
        case .done: return "Done"
        case .failed: return "Failed"
        }
    }
}
