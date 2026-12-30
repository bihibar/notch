import NotchCore
import SwiftUI

struct NotchView: View {
    static let gap: CGFloat = 8

    @ObservedObject var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: Self.gap) {
            NotchBar(sessions: model.activeSessions, notch: model.notchSize)
            if model.isExpanded {
                DetailPanel(model: model)
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { model.panelSize = $0 }
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.92, anchor: .top)))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(reduceMotion ? .easeOut(duration: 0.15) : .snappy(duration: 0.25), value: model.isExpanded)
        .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: model.activeSessions.isEmpty)
    }
}

/// Black, so it reads as part of the hardware. Widens to show status when an agent is active.
private struct NotchBar: View {
    let sessions: [AgentSession]
    let notch: CGSize

    var body: some View {
        HStack(spacing: 0) {
            if let first = sessions.first {
                StateIcon(state: first.state).frame(width: 36)
                Spacer(minLength: 0)
                Text("\(sessions.count)").monospacedDigit().foregroundStyle(.secondary).frame(width: 36)
            }
        }
        .font(.callout.weight(.medium))
        .frame(width: notch.width + (sessions.isEmpty ? 0 : 72), height: notch.height)
        .background(.black, in: UnevenRoundedRectangle(bottomLeadingRadius: 10, bottomTrailingRadius: 10, style: .continuous))
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(sessions.first.map { "\(sessions.count) active agents. \($0.name): \($0.detail)" } ?? "No active agents")
    }
}

private struct DetailPanel: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            agents
            Divider()
            UsageSection(usage: model.usage)
        }
        .padding(16)
        .frame(width: 320)
        .glassPanel(cornerRadius: 20)
        .contextMenu { Button("Quit Notch") { NSApp.terminate(nil) } }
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
    @ViewBuilder func glassPanel(cornerRadius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if #available(macOS 26.0, *) {
            glassEffect(.regular, in: shape)
        } else {
            background(.regularMaterial, in: shape)
        }
    }
}
