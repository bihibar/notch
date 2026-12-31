import SwiftUI

/// One thing turns into another: what was there blurs away while the new one comes into focus in the same place.
struct Melting<Value: Hashable, Content: View>: View {
    let value: Value
    let alignment: Alignment
    let isAnimated: Bool
    let scale: CGFloat
    let content: Content

    init(_ value: Value, alignment: Alignment = .center, isAnimated: Bool = true, scale: CGFloat = 0.8, @ViewBuilder content: () -> Content) {
        (self.value, self.alignment, self.isAnimated, self.scale, self.content) = (value, alignment, isAnimated, scale, content())
    }

    var body: some View {
        ZStack(alignment: alignment) { content.id(value).transition(Melt(scale: scale)) }
            .animation(isAnimated ? Melt.pace : nil, value: value)
    }
}

/// Out of focus and a little smaller on the way in and out.
struct Melt: Transition {
    static let pace = Animation.smooth(duration: 0.28)
    /// Things as wide as a line stay their size, or their ends would slide.
    var scale: CGFloat = 0.8
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content, phase: TransitionPhase) -> some View {
        let isThere = phase.isIdentity
        content
            .blur(radius: isThere || reduceMotion ? 0 : 5)
            .scaleEffect(isThere || reduceMotion ? 1 : scale)
            .opacity(isThere ? 1 : 0)
    }
}

extension View {
    /// Comes and goes out of focus where it is, while the rest makes room.
    func melts() -> some View { transition(Melt(scale: 1)) }
}

/// A symbol that melts into the next one.
struct MeltingSymbol: View {
    let name: String
    init(_ name: String) { self.name = name }

    var body: some View { Melting(name) { Image(systemName: name) } }
}
