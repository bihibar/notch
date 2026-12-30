import SwiftUI

/// Words that come into focus one by one as they're heard, like dictation on Apple's own systems. The rest glides to make room,
/// and older lines move up and out.
struct LiveText: View {
    private struct Word: Identifiable, Equatable {
        let id: Int
        var text: String
        /// Words that arrive together still appear one after another.
        var delay: Double
    }

    let text: String
    /// Grows to this many lines, and only the last ones stay in view after that.
    var limit = 3
    /// Room for this many even with fewer words.
    var least = 3
    @State private var words: [Word] = []
    @State private var next = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        WordFlow(limit: limit, least: least) {
            ForEach(words) { word in
                Text(word.text)
                    .fixedSize()
                    // A line that no longer fits blurs away as it moves up, instead of being cut off.
                    .visualEffect { content, proxy in
                        let frame = proxy.frame(in: .named("lines")), gone = min(1, max(0, -frame.minY / max(1, frame.height * 0.8)))
                        return content.opacity(1 - gone).blur(radius: gone * 6)
                    }
                    .transition(.asymmetric(insertion: arrival.animation(.smooth(duration: 0.38).delay(word.delay)),
                                            removal: .opacity.animation(.easeOut(duration: 0.12))))
            }
        }
        .frame(maxWidth: .infinity)
        .coordinateSpace(.named("lines"))
        .onChange(of: text, initial: true) { _, text in show(text) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
    }

    private var arrival: AnyTransition {
        reduceMotion ? .opacity : .modifier(active: Focus(isIn: false), identity: Focus(isIn: true))
    }

    private struct Focus: ViewModifier {
        let isIn: Bool
        func body(content: Content) -> some View { content.blur(radius: isIn ? 0 : 7).opacity(isIn ? 1 : 0).offset(y: isIn ? 0 : 5) }
    }

    private func show(_ text: String) {
        let new = text.split(whereSeparator: \.isWhitespace).map(String.init)
        // Speech recognition corrects its last few words all the time. Those stay in place; only something else starts over.
        let same = zip(words, new).prefix { Self.isAlike($0.text, $1) }.count
        let isContinued = !words.isEmpty && same >= min(2, words.count, new.count) && same > 0
        // Something else entirely waits until the old words are gone.
        let start = isContinued || words.isEmpty ? 0 : 0.12
        var result: [Word] = [], fresh = 0
        for (index, word) in new.enumerated() {
            if isContinued, index < words.count {
                result.append(Word(id: words[index].id, text: word, delay: 0))
            } else {
                result.append(Word(id: next, text: word, delay: start + min(0.4, Double(fresh) * 0.035)))
                next += 1
                fresh += 1
            }
        }
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.3)) { words = result }
    }

    /// The same word, whatever its capitals and punctuation.
    private static func isAlike(_ a: String, _ b: String) -> Bool {
        func bare(_ text: String) -> String { text.lowercased().filter { $0.isLetter || $0.isNumber } }
        return bare(a) == bare(b)
    }
}

/// Lines of words around the middle, with only the last few in view.
private struct WordFlow: Layout {
    let limit: Int, least: Int

    private func arrange(_ width: CGFloat, _ sizes: [CGSize]) -> (rows: [(range: Range<Int>, width: CGFloat)], height: CGFloat, space: CGFloat) {
        let line = sizes.map(\.height).max() ?? 20, height = line * 1.1, space = line * 0.22
        var rows: [(range: Range<Int>, width: CGFloat)] = [], start = 0, filled: CGFloat = 0
        for (index, size) in sizes.enumerated() {
            let wider = filled + (index == start ? 0 : space) + size.width
            if index > start, wider > width {
                rows.append((start..<index, filled))
                (start, filled) = (index, size.width)
            } else { filled = wider }
        }
        if start < sizes.count { rows.append((start..<sizes.count, filled)) }
        return (rows, height, space)
    }

    /// Words are measured once, not for every frame they move.
    func makeCache(subviews: Subviews) -> [CGSize] { subviews.map { $0.sizeThatFits(.unspecified) } }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache sizes: inout [CGSize]) -> CGSize {
        let width = proposal.width ?? 340
        let (rows, height, _) = arrange(width, sizes)
        return CGSize(width: width, height: height * CGFloat(max(least, min(rows.count, limit))))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache sizes: inout [CGSize]) {
        let (rows, height, space) = arrange(bounds.width, sizes)
        // Starts from the middle and grows both ways.
        let top = bounds.midY - height * CGFloat(min(rows.count, limit)) / 2
        for (number, row) in rows.enumerated() {
            var x = bounds.midX - row.width / 2
            let y = top + CGFloat(number - max(0, rows.count - limit)) * height
            for index in row.range {
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: .unspecified)
                x += sizes[index].width + space
            }
        }
    }
}
