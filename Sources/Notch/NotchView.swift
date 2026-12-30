import NotchCore
import ServiceManagement
import SwiftUI

/// One shape that hangs from the top of the screen: the notch, which grows to hold the details.
struct NotchView: View {
    static let expandedWidth: CGFloat = 380

    @ObservedObject var model: AppModel
    @ObservedObject var assistant: AssistantModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let isOpen = model.isExpanded
        VStack(spacing: 0) {
            NotchBar(item: model.barItem, wingWidth: model.wingWidth)
                .frame(width: isOpen ? Self.expandedWidth : model.collapsedSize.width, height: model.notchSize.height)
            if isOpen {
                Group {
                    if assistant.isOpen { AskView(assistant: assistant) } else { DetailPanel(model: model) }
                }
                .frame(width: Self.expandedWidth)
                .fixedSize()
                .transition(.opacity)
            }
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { model.panelSize = $0 }
        .clipped()
        .background {
            NotchBackground(isOpen: isOpen, notchHeight: model.notchSize.height)
                .padding(.horizontal, -NotchShape.flare)
        }
        // The hardware it grows out of is black, so its content is always light on dark.
        .environment(\.colorScheme, .dark)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(reduceMotion ? nil : .spring(duration: 0.38, bounce: 0.18), value: isOpen)
        .animation(reduceMotion ? nil : .spring(duration: 0.38, bounce: 0.18), value: assistant.isOpen)
        .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: model.wingWidth)
        .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: assistant.phase)
    }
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

/// Solid black around the notch, turning into dark glass below it.
private struct NotchBackground: View {
    let isOpen: Bool
    let notchHeight: CGFloat

    var body: some View {
        let shape = NotchShape(bottomRadius: isOpen ? 28 : 10)
        ZStack {
            if isOpen { Color.clear.glass(in: shape) }
            VStack(spacing: 0) {
                Color.black.frame(height: notchHeight)
                LinearGradient(stops: [
                    .init(color: .black, location: 0),
                    .init(color: .black.opacity(isOpen ? 0.2 : 1), location: 0.4),
                ], startPoint: .top, endPoint: .bottom)
            }
            .clipShape(shape)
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
            case nil:
                EmptyView()
            }
        }
        .monospacedDigit()
        .font(.callout.weight(.medium))
        .accessibilityElement(children: .combine)
    }
}

private struct TimerRow: View {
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

private struct DetailPanel: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(model.ringing) { timer in
                HStack {
                    Label("\(timer.label) is done", systemImage: "bell.fill").font(.headline)
                    Spacer()
                    Button("Stop") { model.dismissRinging() }.buttonStyle(.borderedProminent)
                }
            }
            askButton
            ForEach(model.timers) { TimerRow(timer: $0, cancel: model.cancel) }
            Divider()
            agents
            Divider()
            UsageSection(usage: model.usage)
        }
        .padding(EdgeInsets(top: 12, leading: 20, bottom: 22, trailing: 20))
        .contentShape(Rectangle())
        .contextMenu {
            Toggle("Open at Login", isOn: Binding(
                get: { SMAppService.mainApp.status == .enabled },
                set: { try? $0 ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister() }
            ))
            if model.isConnected { Button("Disconnect Claude Code") { model.disconnect() } }
            Divider()
            Button("Quit Notch") { NSApp.terminate(nil) }
        }
    }

    private var askButton: some View {
        Button { model.assistant.open() } label: {
            HStack(spacing: 10) {
                Image(systemName: "mic.fill").frame(width: 20)
                Text("Ask anything")
                Spacer()
                Text(HotKey.label).font(.callout)
            }
            .foregroundStyle(.secondary)
            .frame(minHeight: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Ask anything")
    }

    @ViewBuilder private var agents: some View {
        if !model.isConnected {
            VStack(alignment: .leading, spacing: 8) {
                Text(model.connectError ?? "Show what your Claude Code sessions are doing.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Connect Claude Code") { model.connect() }
            }
        }
        if !model.sessions.isEmpty {
            let shown = model.sessions.prefix(5)
            VStack(alignment: .leading, spacing: 10) {
                ForEach(shown) { SessionRow(session: $0) }
                if model.sessions.count > shown.count {
                    Text("\(model.sessions.count - shown.count) more").font(.caption).foregroundStyle(.secondary)
                }
            }
        } else if model.isConnected {
            Text("No agents running").font(.callout).foregroundStyle(.secondary)
        }
    }
}

private struct SessionRow: View {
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
private struct StateIcon: View {
    let state: AgentState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Image(systemName: symbol)
            .foregroundStyle(color)
            .symbolEffect(.variableColor.iterative, isActive: state == .working && !reduceMotion)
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

private struct UsageSection: View {
    let usage: SystemUsage

    var body: some View {
        VStack(spacing: 10) {
            row("Memory", "memorychip", usage.memory.map { "\(Format.memory($0.used)) of \(Format.memory($0.total))" },
                fraction: usage.memory?.fraction ?? 0)
            row("CPU", "cpu", usage.cpu.map(Format.percent), fraction: usage.cpu ?? 0)
            row("Disk", "internaldrive", usage.disk.map { "\(Format.disk($0.used)) of \(Format.disk($0.total))" },
                fraction: usage.disk?.fraction ?? 0)
            row("Network", "network", usage.download.map { "↓ \(Format.rate($0))  ↑ \(Format.rate(usage.upload ?? 0))" })
            if let battery = usage.battery {
                row("Battery", battery.isPluggedIn ? "battery.100percent.bolt" : "battery.75percent",
                    Format.percent(battery.fraction) + (battery.isCharging ? ", charging" : ""))
            }
        }
    }

    private func row(_ title: String, _ symbol: String, _ value: String?, fraction: Double? = nil) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol).foregroundStyle(.secondary).frame(width: 20).accessibilityHidden(true)
            VStack(spacing: 4) {
                HStack {
                    Text(title)
                    Spacer()
                    Text(value ?? "–").monospacedDigit().foregroundStyle(.secondary)
                }
                if let fraction {
                    ProgressView(value: fraction).controlSize(.small).accessibilityHidden(true)
                }
            }
        }
        .font(.callout)
        .accessibilityElement(children: .combine)
    }
}

private extension View {
    /// Liquid Glass, or the standard material before macOS 26. Both honor Reduce Transparency.
    @ViewBuilder func glass(in shape: some Shape) -> some View {
        if #available(macOS 26.0, *) {
            glassEffect(.regular, in: shape)
        } else {
            background(.ultraThinMaterial, in: shape)
        }
    }
}
