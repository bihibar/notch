import SwiftUI

// Liquid Glass for the controls on the panel. Before macOS 26 they get the plain look they'd have had anyway.

extension View {
    /// The look of every button inside that doesn't choose its own.
    func glassButtons() -> some View { buttonStyle(GlassButton()) }

    /// The one button that's the obvious next step.
    func prominentGlassButton() -> some View { buttonStyle(GlassButton(isProminent: true)) }

    /// Glass behind a control or a card. `isInteractive` makes it react to the pointer.
    @ViewBuilder func glassSurface(_ shape: some Shape, tint: Color? = nil, isInteractive: Bool = false) -> some View {
        if #available(macOS 26.0, *) {
            // Filled on top of the glass: its own tint is muted here, again because the window is never active.
            background(tint ?? .clear, in: shape).glassEffect(.regular.interactive(isInteractive), in: shape)
        } else {
            background(tint ?? .white.opacity(0.13), in: shape)
        }
    }
}

/// The system's glass buttons look disabled here, because the panel is never the active window.
private struct GlassButton: ButtonStyle {
    var isProminent = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.callout.weight(.medium))
            .lineLimit(1)
            .foregroundStyle(isProminent ? .black : .white)
            .padding(.horizontal, 13)
            .frame(minHeight: 28)
            .glassSurface(Capsule(), tint: isProminent ? .white.opacity(0.92) : nil, isInteractive: true)
            .contentShape(Capsule())
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}
