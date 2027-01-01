import NotchCore
import SwiftUI

/// The first steps: what Notch does once something is connected or allowed, a line each. Plain on the glass, like the front page.
/// Nothing here moves when a line is ticked: every line keeps its place and its height, and only what's inside it changes.
struct WelcomePage: View {
    let model: AppModel
    let isShown: Bool
    /// Long enough to be read.
    private static let farewell = 3.0

    var body: some View {
        let facts = model.welcome, isOpen = model.stage == .open, isOver = isOpen && facts.isFinished, visit = isShown ? model.visits : -1
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Melting(isOver, alignment: .leading, scale: 1) { Text(isOver ? "You're all set" : isOpen ? "Welcome to Notch" : "First steps").font(.headline).accessibilityAddTraits(.isHeader) }
                Melting(isOver, alignment: .leading, scale: 1) { Text(isOver ? "It's up here whenever you need it." : hint).font(.callout).foregroundStyle(.secondary) }
            }
            .lineLimit(1)
            .padding(.horizontal, PanelColumns.inset)
            .padding(.top, 17)
            .padding(.bottom, 8)
            ForEach(facts.lines, id: \.self) { line in
                WelcomeRow(step: facts.step(line), isNext: facts.next == line) { model.press(line) }.help(Self.more(line))
            }
            HStack {
                Melting(facts.done, alignment: .leading, scale: 1) { Text("\(facts.done) of \(facts.lines.count)").monospacedDigit() }.font(.callout).foregroundStyle(.secondary)
                    .accessibilityLabel("\(facts.done) of \(facts.lines.count) done")
                Spacer()
                // Still there once nothing is left to skip, so the page keeps its height.
                LinkButton(isOpen ? "Skip the rest" : "Back to Settings") { model.closeWelcome() }.opacity(isOver ? 0 : 1).allowsHitTesting(!isOver).accessibilityHidden(isOver)
                    .animation(Melt.pace, value: isOver)
            }
            .padding(.horizontal, PanelColumns.inset)
            .padding(.top, 6)
            // The last line of words is as far from the edge below as the first is from the one above.
            .padding(.bottom, 5)
        }
        // Only while it's on screen. A new visit begins again, since the last one ended when the panel closed.
        .task(id: visit) {
            var tick = 0
            while visit >= 0, model.isExpanded, model.page == .welcome, !Task.isCancelled {
                await model.lookAtWelcome(tick)
                tick += 1
                try? await Task.sleep(for: .seconds(1))
            }
        }
        .task(id: isOver ? visit : -1) {
            guard isOver, visit >= 0 else { return }
            try? await Task.sleep(for: .seconds(Self.farewell))
            if !Task.isCancelled, model.isExpanded { model.closeWelcome() }
        }
    }

    /// What a line leaves out, for whoever wants to know before pressing.
    private static func more(_ line: Welcome.Line) -> String {
        switch line {
        case .ai: return "Notch uses the account you already have, through Claude Code or Codex. There's no key to paste."
        case .agents: return "Adds Notch's hooks to ~/.claude/settings.json and keeps your file as settings.json.notch-backup. Settings takes them out again. Other agents are followed without it."
        case .dictation: return "What you say is turned into text on this Mac and typed where the cursor is."
        case .apps: return "Accessibility lets Notch type what you dictate, and press buttons when you ask it to do something in an app."
        case .login: return "Notch has no window and no icon in the Dock, so this is how it comes back after a restart."
        }
    }

    private var hint: String { model.stage == .done ? "What's connected, and what's left." : model.hasNotch ? "Hover over the notch to open it." : "Point at the top of the screen to open it." }
}

/// A line of the list: whether it's done, what it is, what it takes, and the one thing to press.
private struct WelcomeRow: View {
    let step: Welcome.Step
    let isNext: Bool
    let press: () -> Void

    var body: some View {
        HStack(spacing: PanelColumns.gap) {
            Tick(isDone: step.isDone)
            VStack(alignment: .leading, spacing: 1) {
                Text(step.title).font(.body.weight(.medium)).foregroundStyle(step.isDone ? .secondary : .primary)
                // As tall as its words whichever way they're drawn, so the title above never moves.
                Melting(step.detail, alignment: .leading, scale: 1) { detail }.frame(height: 14, alignment: .leading)
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            Melting("\(step.button ?? "") \(isNext)", alignment: .trailing, scale: 1) {
                if let button = step.button {
                    // The next one stands out. The others can be pressed in any order.
                    if isNext { Button(button, action: press).prominentGlassButton() } else { Button(button, action: press) }
                }
            }
            .fixedSize()
        }
        .padding(.horizontal, PanelColumns.inset)
        .frame(height: PanelColumns.row)
        .animation(Melt.pace, value: step.isDone)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var detail: some View {
        if step.isWaiting { ShimmerText(step.detail, font: .preferredFont(forTextStyle: .subheadline)) } else {
            // The key as it's printed on the keyboard, in the color of the words.
            let parts = step.detail.components(separatedBy: "🌐")
            (parts.count == 2 ? Text(parts[0]) + Text(Image(systemName: "globe")) + Text(parts[1]) : Text(step.detail))
                .font(.subheadline).foregroundStyle(.secondary).accessibilityLabel(step.detail.replacingOccurrences(of: "🌐", with: "the Globe key"))
        }
    }
}

/// An empty circle until it's done. Exactly as wide as it looks, so its edge is the edge of the words above and below.
private struct Tick: View {
    let isDone: Bool

    var body: some View {
        Melting(isDone) {
            if isDone {
                Circle().fill(.green).overlay { Image(systemName: "checkmark").font(.system(size: 9, weight: .heavy)).foregroundStyle(.black) }
            } else {
                Circle().strokeBorder(.white.opacity(0.28), lineWidth: 1.5)
            }
        }
        .frame(width: 18, height: 18)
        .accessibilityLabel(isDone ? "Done" : "To do")
    }
}
