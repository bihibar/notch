import NotchCore
import SwiftUI
import UniformTypeIdentifiers

/// One shape that hangs from the top of the screen: the notch, which grows to hold the details.
struct NotchView: View {
    static let expandedWidth: CGFloat = 380

    @ObservedObject var model: AppModel
    @ObservedObject var assistant: AssistantModel
    @ObservedObject var calls: CallsModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let opening = Animation.spring(duration: 0.38, bounce: 0.18)
    /// No bounce: shrinking past the real notch and back reads as a twitch.
    private static let closing = Animation.spring(duration: 0.3, bounce: 0)

    var body: some View {
        let isOpen = model.isDrawn
        VStack(spacing: 0) {
            NotchBar(item: model.barItem, wingWidth: model.wingWidth)
                .frame(width: isOpen ? Self.expandedWidth : model.collapsedSize.width, height: model.notchSize.height)
            if isOpen {
                VStack(alignment: .leading, spacing: 12) {
                    UsageRow(model: model)
                    // Not stacked: while one page replaces another, the panel would be as tall as both.
                    Frozen(!model.isExpanded) { ZStack(alignment: .topLeading) {
                        if assistant.isOpen { AskView(assistant: assistant) } else {
                            Group {
                                switch model.page {
                                case .home: HomeView(model: model, calls: calls)
                                case .conductor: ConductorPage(model: model)
                                case .settings: SettingsPage(model: model, calls: calls)
                                case .chat: if let chat = model.chat { ChatPage(model: model, chat: chat) }
                                }
                            }
                            // The page being left goes at once; two overlapping lists can't be read.
                            .transition(.asymmetric(insertion: .opacity, removal: .identity))
                        }
                    } }
                    .equatable()
                }
                .padding(EdgeInsets(top: 8, leading: 18, bottom: 18, trailing: 18))
                .glassButtons()
                .contentShape(Rectangle())
                .onDrop(of: [.fileURL, .image], isTargeted: nil, perform: drop)
                .frame(width: Self.expandedWidth)
                .fixedSize()
                // Leaving, it's almost invisible after 0.15 s, before the shape cuts through it. The long tail is
                // there because taking the views down costs a frame, which would show while the shape is moving.
                .transition(model.bends ? .identity : .asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.2).delay(0.05)),
                                        removal: .opacity.animation(.timingCurve(0.1, 0.9, 0.2, 1, duration: 0.45))))
            }
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { model.panelSize = $0 }
        .clipped()
        .background {
            NotchBackground(isOpen: isOpen, isSolid: model.isSolid, notchHeight: model.notchSize.height)
                .padding(.horizontal, -NotchShape.flare)
        }
        // The hardware it grows out of is black, so its content is always light on dark.
        .environment(\.colorScheme, .dark)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(reduceMotion || model.bends ? nil : isOpen ? Self.opening : Self.closing, value: isOpen)
        .animation(reduceMotion ? nil : Self.opening, value: assistant.isOpen)
        .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: model.wingWidth)
        .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: assistant.phase)
        .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: model.page)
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
private struct NotchShape: Shape {
    static let flare: CGFloat = 8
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

/// Solid black around the notch, turning into glass below it.
private struct NotchBackground: View {
    let isOpen: Bool
    /// While it bends, when glass can't show what's behind it.
    let isSolid: Bool
    let notchHeight: CGFloat
    /// Keeps the glass until the shape has finished closing. Removed any earlier, it would stay behind at full size and fade.
    @State private var keepsGlass = false

    var body: some View {
        let shape = NotchShape(bottomRadius: isOpen ? 28 : 10)
        ZStack {
            if isOpen || keepsGlass { glass(shape).transition(.identity) }
            VStack(spacing: 0) {
                Color.black.frame(height: notchHeight)
                // Dark at the top to join the hardware. Clear enough below for the glass to bend what's behind it.
                LinearGradient(stops: [
                    .init(color: .black, location: 0),
                    .init(color: .black.opacity(isOpen && !isSolid ? 0.6 : 1), location: 0.35),
                    .init(color: .black.opacity(isOpen && !isSolid ? 0.3 : 1), location: 1),
                ], startPoint: .top, endPoint: .bottom)
            }
            .clipShape(shape)
        }
        // Makes glass that has just been added grow with the shape instead of starting at full size.
        .geometryGroup()
        .task(id: isOpen) {
            if !isOpen { try? await Task.sleep(for: .seconds(0.6)) }
            if !Task.isCancelled { keepsGlass = isOpen }
        }
    }

    /// Liquid Glass, or the standard material before macOS 26. Both honor Reduce Transparency.
    @ViewBuilder private func glass(_ shape: NotchShape) -> some View {
        if #available(macOS 26.0, *) {
            // Reaches above the screen, so only the bottom corners show.
            ClearGlass(cornerRadius: 28).padding(.horizontal, NotchShape.flare).padding(.top, -60)
        } else {
            Color.clear.background(.ultraThinMaterial, in: shape)
        }
    }
}

/// Status on either side of the notch: agents, or a running timer.
private struct NotchBar: View {
    let item: AppModel.BarItem?
    let wingWidth: CGFloat

    var body: some View {
        HStack(spacing: 0) {
            switch item {
            case .agents(let session, let count):
                StateIcon(state: session.state).frame(width: wingWidth)
                Spacer(minLength: 0)
                Text("\(count)").foregroundStyle(.secondary).frame(width: wingWidth)
                    .accessibilityLabel("\(count) active agents. \(session.name): \(session.detail)")
            case .timer(let timer):
                Image(systemName: "timer").foregroundStyle(.orange).frame(width: wingWidth).accessibilityHidden(true)
                Spacer(minLength: 0)
                TimelineView(.periodic(from: timer.end, by: 1)) { context in
                    Text(timer.remaining(at: context.date)).foregroundStyle(.orange)
                }
                .frame(width: wingWidth)
            case .call(let since):
                Image(systemName: "record.circle").foregroundStyle(.red).frame(width: wingWidth).accessibilityLabel("Transcribing a call")
                Spacer(minLength: 0)
                // Minutes only, so a long call isn't an hour of redrawing.
                TimelineView(.periodic(from: since, by: 60)) { context in
                    Text("\(max(0, Int(context.date.timeIntervalSince(since) / 60)))m").foregroundStyle(.secondary)
                }
                .frame(width: wingWidth)
            case nil:
                EmptyView()
            }
        }
        .monospacedDigit()
        .font(.callout.weight(.medium))
        .accessibilityElement(children: .combine)
    }
}

struct TimerRow: View {
    let timer: Countdown
    let cancel: (Countdown) -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "timer").foregroundStyle(.orange).frame(width: 20).accessibilityHidden(true)
            Text(timer.label).font(.headline).lineLimit(1)
            Spacer()
            TimelineView(.periodic(from: timer.end, by: 1)) { context in
                Text(timer.remaining(at: context.date)).monospacedDigit().foregroundStyle(.secondary)
            }
            Button { cancel(timer) } label: { Image(systemName: "xmark.circle.fill") }
                .buttonStyle(.plain)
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
            TimelineView(.periodic(from: .now, by: 1)) { context in
                Text(Format.elapsed(context.date.timeIntervalSince(session.since)))
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Each state has its own symbol, so color is never the only cue.
struct StateIcon: View {
    let state: AgentState

    var body: some View {
        Group {
            if state == .working {
                WorkingDots().accessibilityElement()
            } else {
                Image(systemName: symbol).foregroundStyle(color)
            }
        }
        .accessibilityLabel(label)
    }

    private var symbol: String {
        switch state {
        case .idle: return "circle"
        case .working: return "ellipsis"
        case .needsYou: return "exclamationmark.bubble.fill"
        case .done: return "checkmark.circle.fill"
        case .failed: return "exclamationmark.triangle.fill"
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
