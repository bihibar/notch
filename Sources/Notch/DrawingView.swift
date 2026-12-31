import NotchCore
import SwiftUI

/// Draws an answer. Words are straight on the glass, and what's drawn is on cards as wide as the panel's fields.
struct DrawingView: View {
    let drawing: Drawing
    /// While talking, an answer that's a single thing is in the middle. In a chat everything starts at the left.
    var mayCenter = true
    /// It was already there to read, so it doesn't come into being again.
    var isOld = false
    /// Nil once it's too late to choose.
    var pick: ((String) -> Void)?

    var body: some View {
        let isCentered = mayCenter && drawing.isStatement
        VStack(spacing: 0) {
            ForEach(Array(drawing.pieces.enumerated()), id: \.offset) { index, piece in
                // Cards are closer to each other than to words.
                let isCard = piece.isCard, follows = index > 0 && drawing.pieces[index - 1].isCard
                Forming(order: index, isThere: isOld) { PieceView(piece: piece, isCentered: isCentered, sky: sky(before: index), pick: pick).equatable() }
                    .padding(.top, index == 0 ? 0 : isCard && follows ? 8 : 16)
            }
        }
        .padding(.horizontal, PanelColumns.answer)
        .frame(maxWidth: .infinity)
    }
}

extension DrawingView {
    /// The weather that the hours belong to.
    private func sky(before index: Int) -> String? {
        guard case .everyday(.hours) = drawing.pieces[index] else { return nil }
        for case .everyday(.weather(let weather)) in drawing.pieces[..<index].reversed() { return weather.symbol }
        return nil
    }
}

extension Drawing.Piece {
    /// It reaches the edges of the panel's fields. Words stay as far in as they are on a card.
    var isCard: Bool {
        switch self {
        case .title, .text, .list, .icon, .stars, .quote, .tags, .keys, .split: false
        case .stats(let all): all.count > 1
        default: true
        }
    }
}

private struct PieceView: View, Equatable {
    let piece: Drawing.Piece
    let isCentered: Bool
    let sky: String?
    let pick: ((String) -> Void)?

    private var side: Alignment { isCentered ? .center : .leading }

    /// What's there stays as it is while more is written below it.
    nonisolated static func == (old: Self, new: Self) -> Bool { old.piece == new.piece && old.isCentered == new.isCentered && old.sky == new.sky && (old.pick == nil) == (new.pick == nil) }

    var body: some View {
        switch piece {
        case .title(let text): Text(text).font(.headline).lineLimit(2).multilineTextAlignment(isCentered ? .center : .leading).frame(maxWidth: .infinity, alignment: side)
        case .text(let text):
            if isCentered { LiveText(text: text, limit: 14, least: 1).font(.body.weight(.medium)) } else {
                Text(text).font(.body).lineSpacing(2).textSelection(.enabled).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            }
        case .stats(let stats): StatsPiece(stats: stats, isCentered: isCentered)
        case .bars(let points): ChartPiece(points: points, isLine: false)
        case .line(let points): ChartPiece(points: points, isLine: true)
        case .share(let points): SharePiece(points: points)
        case .rank(let points): RankPiece(points: points)
        case .rings(let rings): RingsPiece(rings: rings)
        case .progress(let value, let label): ProgressPiece(value: value, label: label)
        case .steps(let steps, let now): StepsPiece(steps: steps, now: now)
        case .path(let places): PathPiece(places: places)
        case .rows(let rows): Lines(rows, spacing: 12) { row in Line(title: row.title, detail: row.detail, end: row.end) }.scene()
        case .list(let items, let isNumbered):
            Lines(Array(items.enumerated()).map { ListItem(mark: isNumbered ? "\($0.offset + 1)" : "", text: $0.element) }, spacing: 8) { item in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Group { if item.mark.isEmpty { Circle().fill(.white.opacity(0.5)).frame(width: 5, height: 5).offset(y: -3) } else { Text(item.mark).foregroundStyle(.secondary).monospacedDigit() } }.frame(width: 16)
                    Text(item.text).lineLimit(3).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        case .checks(let checks):
            Lines(checks, spacing: 8) { check in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: check.isDone ? "checkmark.circle.fill" : "circle").foregroundStyle(.white.opacity(check.isDone ? 1 : 0.4)).frame(width: 16).accessibilityLabel(check.isDone ? "Done" : "To do")
                    Text(check.title).foregroundStyle(check.isDone ? .secondary : .primary).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .scene()
        case .events(let events): EventsPiece(events: events).scene()
        case .people(let people):
            Lines(people) { person in
                HStack(spacing: 10) {
                    Text(person.title.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined().uppercased()).font(.caption.weight(.semibold))
                        .frame(width: 28, height: 28).background(.white.opacity(0.16), in: Circle()).accessibilityHidden(true)
                    Line(title: person.title, detail: person.detail, end: person.end)
                }
            }
            .scene()
        case .table(let lines): TablePiece(lines: lines).scene()
        case .icon(let symbol, let value, let label):
            HStack(spacing: 14) {
                Image(systemName: symbol).symbolRenderingMode(.multicolor).font(.system(size: 34)).frame(height: 40).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    if !value.isEmpty { Text(value).font(.title.weight(.semibold)).monospacedDigit() }
                    if !label.isEmpty { Text(label).font(.callout).foregroundStyle(.secondary) }
                }
                .lineLimit(1).minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity, alignment: side)
        case .days(let days): DaysPiece(days: days)
        case .score(let sides) where sides.count > 1: EverydayView(piece: .match(.init(home: sides[0], away: sides[1])))
        case .score(let sides):
            HStack(spacing: 14) {
                Text(sides[0].label).frame(maxWidth: .infinity, alignment: .trailing)
                Text("\(sides[0].text) : \(sides[1].text)").font(.title.weight(.semibold)).monospacedDigit().fixedSize()
                Text(sides[1].label).frame(maxWidth: .infinity, alignment: .leading)
            }
            .font(.body.weight(.medium)).lineLimit(2)
        case .stars(let value, let label):
            HStack(spacing: 8) {
                HStack(spacing: 3) {
                    ForEach(0..<5, id: \.self) { index in
                        let rest = value - Double(index)
                        Image(systemName: rest >= 0.75 ? "star.fill" : rest >= 0.25 ? "star.leadinghalf.filled" : "star").foregroundStyle(rest >= 0.25 ? .yellow : .white.opacity(0.3))
                    }
                }
                Text(value, format: .number.precision(.fractionLength(0...1))).fontWeight(.semibold).monospacedDigit()
                if !label.isEmpty { Text(label).foregroundStyle(.secondary).lineLimit(1) }
            }
            .font(.body).frame(maxWidth: .infinity, alignment: side).accessibilityElement(children: .ignore).accessibilityLabel("\(label) \(value.formatted()) of 5 stars")
        case .countdown(let date, let label): CountdownPiece(date: date, label: label)
        case .quote(let text, let by):
            VStack(alignment: isCentered ? .center : .leading, spacing: 6) {
                Text("“\(text)”").font(.title3.weight(.medium)).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                if !by.isEmpty { Text(by).font(.callout).foregroundStyle(.secondary) }
            }
            .multilineTextAlignment(isCentered ? .center : .leading).frame(maxWidth: .infinity, alignment: side)
        case .note(let text, let tone): NotePiece(text: text, tone: tone)
        case .code(let text): CodePiece(text: text)
        case .link(let title, let url): LinkPiece(title: title, url: url)
        case .colors(let colors): ColorsPiece(colors: colors)
        case .tags(let tags):
            Wrap(isCentered: isCentered) { ForEach(Array(tags.enumerated()), id: \.offset) { Text($0.element).font(.callout.weight(.medium)).lineLimit(1).padding(.horizontal, 11).frame(height: 26).background(.white.opacity(0.14), in: Capsule()) } }
        case .keys(let keys, let label):
            HStack(spacing: 6) {
                ForEach(Array(keys.enumerated()), id: \.offset) {
                    Text($0.element).font(.system(size: 14, weight: .medium)).frame(minWidth: 18).padding(.horizontal, 6).frame(height: 30)
                        .background(.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                if !label.isEmpty { Text(label).font(.body).foregroundStyle(.secondary).lineLimit(1).padding(.leading, 6) }
            }
            .frame(maxWidth: .infinity, alignment: side)
        case .split: Divider().overlay(.white.opacity(0.12))
        case .choices(let choices): ChoicesPiece(choices: choices, pick: pick)
        case .everyday(let piece): EverydayView(piece: piece, sky: sky)
        }
    }
}

private struct ListItem { var mark: String, text: String }

/// One thing under the other.
struct Lines<Item, Content: View>: View {
    let items: [Item]
    var spacing: CGFloat
    let content: (Item) -> Content

    init(_ items: [Item], spacing: CGFloat = 10, @ViewBuilder content: @escaping (Item) -> Content) { (self.items, self.spacing, self.content) = (items, spacing, content) }

    var body: some View {
        VStack(spacing: spacing) { ForEach(items.indices, id: \.self) { content(items[$0]).font(.body) } }
    }
}

/// What it is on the left, and what there is to say about it on the right.
struct Line: View {
    let title: String, detail: String, end: String

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.body.weight(.medium))
                if !detail.isEmpty { Text(detail).font(.callout).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 8)
            Text(end).font(.callout).foregroundStyle(.secondary).monospacedDigit().layoutPriority(1)
        }
        .lineLimit(1)
    }
}

private struct StatsPiece: View {
    let stats: [Drawing.Stat]
    let isCentered: Bool

    /// Less isn't always worse, so only more has a color.
    private func color(_ change: String) -> Color { change.hasPrefix("+") ? Color(hue: 0.38, saturation: 0.5, brightness: 1) : .white.opacity(0.65) }

    var body: some View {
        if let only = stats.first, stats.count == 1 {
            // One number on its own is the whole answer.
            VStack(alignment: isCentered ? .center : .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(only.value).font(Say.big(44)).monospacedDigit().minimumScaleFactor(0.5)
                    if !only.change.isEmpty { Text(only.change).font(Say.main).foregroundStyle(color(only.change)).fixedSize() }
                }
                if !only.label.isEmpty { Text(only.label).font(Say.main).foregroundStyle(.white.opacity(0.65)) }
            }
            .lineLimit(1).frame(maxWidth: .infinity, alignment: isCentered ? .center : .leading)
        } else {
            let hasChange = stats.contains { !$0.change.isEmpty }
            LobeRow(items: stats, fill: .white.opacity(0.12), height: hasChange ? 92 : 78) { _, stat in
                VStack(spacing: 0) {
                    Text(stat.value).font(.system(size: 24, weight: .semibold)).monospacedDigit()
                    Text(stat.label).font(Say.small).foregroundStyle(.white.opacity(0.65))
                    if hasChange { Text(stat.change.isEmpty ? " " : stat.change).font(Say.small.weight(.semibold)).foregroundStyle(color(stat.change)) }
                }
                .lineLimit(1).minimumScaleFactor(0.5).padding(.horizontal, 10)
            }
            .scene(.plain, inset: 8) { Glow(.blue.opacity(0.35), size: 230) }
        }
    }
}

private struct ChartPiece: View {
    let points: [Drawing.Point]
    let isLine: Bool

    var body: some View {
        let top = points.indices.max { points[$0].value < points[$1].value } ?? 0, chosen = isLine ? max(0, points.count - 1) : top
        VStack(spacing: 0) {
            if points.indices.contains(chosen) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(points[chosen].text).font(.system(size: 28, weight: .semibold)).monospacedDigit()
                    Text(points[chosen].label).font(Say.main).foregroundStyle(Hue.day.tint)
                    Spacer(minLength: 0)
                }
                .lineLimit(1).minimumScaleFactor(0.6)
            }
            Spacer(minLength: 8)
            if isLine {
                HStack { Text(points.first?.label ?? ""); Spacer(); Text(points.last?.label ?? "") }.font(Say.small).foregroundStyle(.white.opacity(0.65)).lineLimit(1)
            } else { bars(top) }
        }
        .frame(height: 150)
        .scene(.plain) { if isLine { CourseArt(values: points.map(\.value), color: .blue, top: 74, bottom: 48) } else { Glow(.blue.opacity(0.4), size: 240) } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(points.map { "\($0.label) \($0.text)" }.joined(separator: ", "))
    }

    /// Each stands in its own glass. What's below nothing hangs from the line.
    private func bars(_ top: Int) -> some View {
        let most = max(0.001, points.map { abs($0.value) }.max() ?? 1), isMany = points.count > 8
        return HStack(alignment: .bottom, spacing: isMany ? 3 : 8) {
            ForEach(Array(points.enumerated()), id: \.offset) { index, point in
                VStack(spacing: 6) {
                    GeometryReader { place in
                        let shape = RoundedRectangle(cornerRadius: min(14, place.size.width / 2), style: .continuous), isLess = point.value < 0
                        ZStack(alignment: .bottom) {
                            shape.fill(.white.opacity(0.07))
                            shape.fill(LinearGradient(colors: (isLess ? [.orange, .red] : [Color(hue: 0.53, saturation: 0.55, brightness: 1), Color(hue: 0.62, saturation: 0.8, brightness: 0.95)]).map { $0.opacity(index == top || isLess ? 1 : 0.5) }, startPoint: .top, endPoint: .bottom))
                                .overlay(alignment: .top) { if index == top { Capsule().fill(.white.opacity(0.75)).frame(height: 2.5).padding(.horizontal, min(8, place.size.width / 4)).padding(.top, 3) } }
                                .frame(height: max(min(10, place.size.width), place.size.height * abs(point.value) / most))
                        }
                    }
                    if !isMany || index == 0 || index == points.count - 1 { Text(point.label).font(Say.small).foregroundStyle(index == top ? .white : .white.opacity(0.6)).lineLimit(1).minimumScaleFactor(0.7).fixedSize(horizontal: isMany, vertical: true).frame(maxWidth: .infinity, alignment: isMany ? index == 0 ? .leading : .trailing : .center) } else { Text(" ").font(Say.small) }
                }
                .frame(maxWidth: 52)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

/// Parts of a whole. The largest is in the middle.
private struct SharePiece: View {
    let points: [Drawing.Point]

    /// Blue, lighter for every part, like the light.
    private func color(_ index: Int) -> Color {
        let step = Double(index) / Double(max(1, points.count - 1))
        return Color(hue: 0.6 - 0.07 * step, saturation: 0.72 - 0.6 * step, brightness: 1)
    }

    var body: some View {
        let all = max(0.001, points.reduce(0) { $0 + $1.value }), most = points.max { $0.value < $1.value }
        func part(_ point: Drawing.Point) -> String { (point.value / all).formatted(.percent.precision(.fractionLength(0))) }
        return ArchShare(parts: points.enumerated().map { .init(label: $1.label, text: part($1), value: $1.value, color: color($0)) }, middle: most.map(part) ?? "", unit: most?.label ?? "")
    }
}

private struct RankPiece: View {
    let points: [Drawing.Point]

    var body: some View {
        let most = max(points.map(\.value).max() ?? 1, 0.001)
        VStack(spacing: 6) { ForEach(Array(points.enumerated()), id: \.offset) { _, point in Band(title: point.label, end: point.text, value: point.value / most, color: Color(hue: 0.6, saturation: 0.8, brightness: 0.95).opacity(point.value == most ? 1 : 0.7)) } }.scene(inset: 8)
    }
}

private struct RingsPiece: View {
    let rings: [Drawing.Point]

    var body: some View {
        let colors = [Color(hue: 0.96, saturation: 0.7, brightness: 1), Color(hue: 0.33, saturation: 0.65, brightness: 0.95), Color(hue: 0.52, saturation: 0.65, brightness: 1)]
        HStack(alignment: .top, spacing: 12) {
            ForEach(Array(rings.enumerated()), id: \.offset) { index, ring in
                let color = colors[index % 3], value = min(1, max(0.02, ring.value))
                VStack(spacing: 8) {
                    ZStack {
                        Circle().stroke(color.opacity(0.2), lineWidth: 11)
                        Circle().trim(from: 0, to: value).stroke(AngularGradient(colors: [color.mix(.black, 0.35), color.mix(.white, 0.25)], center: .center, startAngle: .zero, endAngle: .degrees(360 * value)), style: StrokeStyle(lineWidth: 11, lineCap: .round)).rotationEffect(.degrees(-90))
                        // The end of it, on top of its start once it's all the way around.
                        Circle().fill(.white).frame(width: 7, height: 7).offset(y: -36).rotationEffect(.degrees(360 * value))
                        Text(ring.text).font(Say.main).monospacedDigit().minimumScaleFactor(0.5).padding(.horizontal, 12)
                    }
                    .frame(width: 72, height: 72).padding(6)
                    if !ring.label.isEmpty { Text(ring.label).font(Say.small).foregroundStyle(color.mix(.white, 0.35)) }
                }
                .lineLimit(1).frame(maxWidth: .infinity)
            }
        }
        .scene()
    }
}

private struct ProgressPiece: View {
    let value: Double
    let label: String

    var body: some View {
        VStack(spacing: 12) {
            HStack { Text(label).lineLimit(1); Spacer(); Text(value, format: .percent.precision(.fractionLength(0))).monospacedDigit() }.font(Say.main)
            Track(value: value, color: .blue, height: 32)
        }
        .scene(.plain) { Glow(.blue.opacity(0.3), at: .bottomLeading, size: 260) }.accessibilityElement(children: .combine)
    }
}

/// What's done is lit, and it runs into the one it's at.
private struct StepsPiece: View {
    let steps: [String]
    let now: Int

    var body: some View {
        let count = max(1, steps.count)
        VStack(spacing: 8) {
            GeometryReader { place in
                let each = place.size.width / CGFloat(count), at = CGFloat(min(now, count - 1))
                ZStack(alignment: .topLeading) {
                    Capsule().fill(.black.opacity(0.26))
                    Capsule().fill(LinearGradient(colors: [.blue.opacity(0.55), .blue], startPoint: .leading, endPoint: .trailing)).frame(width: now >= count ? place.size.width : each * (at + 0.5) + 18)
                    ForEach(0..<count, id: \.self) { index in
                        Group {
                            if index < now { Image(systemName: "checkmark").font(.system(size: 13, weight: .heavy)) }
                            else if index == now { Bead(color: .blue, width: 30, height: 30).overlay { Text("\(index + 1)").font(.system(size: 14, weight: .bold)).monospacedDigit() } }
                            else { Goal(color: .white.opacity(0.5)) }
                        }
                        .position(x: each * (CGFloat(index) + 0.5), y: 18)
                    }
                }
            }
            .frame(height: 36)
            HStack(alignment: .top, spacing: 0) {
                ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                    Text(step).font(Say.small.weight(index == now ? .semibold : .medium)).foregroundStyle(.white.opacity(index == now ? 1 : 0.65))
                        .lineLimit(2).multilineTextAlignment(.center).minimumScaleFactor(0.8).padding(.horizontal, 3).frame(maxWidth: .infinity)
                }
            }
        }
        .scene()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(now < steps.count ? "\(steps[now]), step \(now + 1) of \(steps.count)" : "All done")
    }
}

private struct PathPiece: View {
    let places: [String]

    var body: some View {
        LobeRow(items: places, fill: .white.opacity(0.13), height: 56) { _, place in Text(place).font(places.count > 3 ? Say.small.weight(.semibold) : Say.main).lineLimit(2).multilineTextAlignment(.center).minimumScaleFactor(0.6).padding(.horizontal, 10) }
            .scene(inset: 8).accessibilityElement(children: .ignore).accessibilityLabel(places.joined(separator: " to "))
    }
}

/// Times down the left, joined by a line.
private struct EventsPiece: View {
    let events: [Drawing.Row]

    var body: some View {
        Grid(alignment: .topLeading, horizontalSpacing: 12, verticalSpacing: 0) {
            ForEach(Array(events.enumerated()), id: \.offset) { index, event in
                GridRow {
                    Text(event.end).font(.callout).foregroundStyle(.secondary).monospacedDigit().lineLimit(1).fixedSize().gridColumnAlignment(.trailing).padding(.top, 1)
                    VStack(spacing: 4) {
                        Circle().fill(.white).frame(width: 7, height: 7).padding(.top, 6)
                        if index < events.count - 1 { Capsule().fill(.white.opacity(0.2)).frame(width: 1.5).frame(maxHeight: .infinity) }
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(event.title).font(.body.weight(.medium)).lineLimit(2)
                        if !event.detail.isEmpty { Text(event.detail).font(.callout).foregroundStyle(.secondary).lineLimit(1) }
                    }
                    .padding(.bottom, index < events.count - 1 ? 12 : 0).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct TablePiece: View {
    let lines: [[String]]

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 9) {
            ForEach(Array(lines.enumerated()), id: \.offset) { number, line in
                GridRow {
                    ForEach(Array(line.enumerated()), id: \.offset) { column, text in
                        Text(text).font(number == 0 && column > 0 ? .body.weight(.semibold) : .callout).foregroundStyle(column == 0 ? .secondary : .primary)
                            .lineLimit(2).multilineTextAlignment(column == 0 ? .leading : .trailing).fixedSize(horizontal: false, vertical: true)
                            .monospacedDigit().frame(maxWidth: .infinity, alignment: column == 0 ? .leading : .trailing)
                    }
                }
                if number == 0, lines.count > 1 { Divider().overlay(.white.opacity(0.1)) }
            }
        }
    }
}

private struct DaysPiece: View {
    let days: [Drawing.Day]

    var body: some View {
        let hasSymbol = days.contains { $0.symbol != nil }, hasLow = days.contains { !$0.low.isEmpty }
        LobeRow(items: days, now: 0, fill: .white.opacity(0.1), height: 62 + (hasSymbol ? 34 : 0) + (hasLow ? 18 : 0)) { _, day in
            VStack(spacing: 4) {
                Text(day.name).font(Say.small).foregroundStyle(.white.opacity(0.65))
                if hasSymbol { Group { if let symbol = day.symbol { Image(systemName: symbol).symbolRenderingMode(.multicolor).font(.system(size: 19)) } else { Color.clear } }.frame(height: 26).accessibilityHidden(true) }
                Text(day.value).font(Say.main)
                if hasLow { Text(day.low).font(Say.small).foregroundStyle(.white.opacity(0.65)) }
            }
            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.6).padding(.horizontal, 4)
        }
        .scene(inset: 8)
    }
}

/// The sun comes up over the last day of waiting.
private struct CountdownPiece: View {
    let date: Date, label: String

    var body: some View {
        // Only moves as often as what it says does.
        TimelineView(.periodic(from: date, by: abs(date.timeIntervalSinceNow) < 86400 ? 1 : 3600)) { context in
            let left = date.timeIntervalSince(context.date), up = 1 - min(1, max(0, left / 86400)), hue = Hue.ember
            VStack(spacing: 0) {
                said(Self.left(left), hue.tint).font(Say.big(40)).monospacedDigit()
                if !label.isEmpty { Text(label).font(Say.main).foregroundStyle(hue.tint) }
            }
            .lineLimit(1).minimumScaleFactor(0.5).frame(maxWidth: .infinity).padding(.bottom, 50)
            .scene(hue) {
                GeometryReader { place in
                    let y = place.size.height + 14 - 26 * up
                    Glow(Color(hue: 0.13, saturation: 0.7, brightness: 1).opacity(0.75), at: .init(x: 0.5, y: y / place.size.height), size: 150)
                    Circle().fill(LinearGradient(colors: [Color(hue: 0.16, saturation: 0.35, brightness: 1), Color(hue: 0.12, saturation: 0.75, brightness: 1)], startPoint: .top, endPoint: .bottom)).frame(width: 76, height: 76).position(x: place.size.width / 2, y: y)
                }
            }
        }
    }

    private static func left(_ seconds: TimeInterval) -> String {
        guard seconds > 0 else { return "Now" }
        let all = Int(seconds.rounded(.up)), days = all / 86400, hours = all / 3600
        if days > 0 { return days == 1 ? "1 day" : "\(days) days" }
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, all / 60 % 60, all % 60) : String(format: "%d:%02d", all / 60, all % 60)
    }
}

private struct NotePiece: View {
    let text: String
    let tone: Drawing.Tone

    var body: some View {
        let (symbol, color): (String, Color) = switch tone {
        case .info: ("info.circle.fill", .white)
        case .good: ("checkmark.circle.fill", .green)
        case .warning: ("exclamationmark.triangle.fill", .orange)
        case .bad: ("xmark.octagon.fill", .red)
        }
        HStack(alignment: .firstTextBaseline, spacing: 9) {
            Image(systemName: symbol).foregroundStyle(color).accessibilityHidden(true)
            Text(text).font(.body.weight(.medium)).lineSpacing(1).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
        }
        .scene(.plain) { Glow(color.opacity(tone == .info ? 0.1 : 0.42), at: .leading, size: 240) }
    }
}

private struct CodePiece: View {
    let text: String

    var body: some View {
        HStack(spacing: 10) {
            Text(text).font(.system(size: 12.5, design: .monospaced)).lineLimit(4).textSelection(.enabled).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            CopyButton {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            }
            .fixedSize()
        }
        .scene()
    }
}

/// Says where it leads, because the answer may come from a page someone else wrote.
private struct LinkPiece: View {
    let title: String
    let url: URL
    @State private var isHovered = false

    var body: some View {
        Button { NSWorkspace.shared.open(url) } label: {
            HStack(spacing: 10) {
                Image(systemName: "safari").foregroundStyle(.secondary).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.body.weight(.medium))
                    Text(url.host ?? "").font(.callout).foregroundStyle(.secondary)
                }
                .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "arrow.up.right").font(.callout.weight(.semibold)).foregroundStyle(.secondary).accessibilityHidden(true)
            }
            .scene().brightness(isHovered ? 0.06 : 0).contentShape(Rectangle())
        }
        .buttonStyle(PressedButton())
        .onHover { isHovered = $0 }
    }
}

private struct ColorsPiece: View {
    let colors: [Drawing.Swatch]

    private static func color(_ hex: UInt32) -> Color { Color(.sRGB, red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255) }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 0) { ForEach(Array(colors.enumerated()), id: \.offset) { Self.color($0.element.hex) } }.frame(height: 64)
                .clipShape(Lobes(count: colors.count)).overlay { Lobes(count: colors.count).stroke(.white.opacity(0.18)) }
            HStack(alignment: .top, spacing: 5) {
                ForEach(Array(colors.enumerated()), id: \.offset) { _, swatch in
                    VStack(spacing: 1) {
                        if !swatch.name.isEmpty { Text(swatch.name).font(Say.small.weight(.semibold)) }
                        Text(String(format: "#%06X", swatch.hex)).font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.65)).textSelection(.enabled)
                    }
                    .lineLimit(1).minimumScaleFactor(0.6).padding(.horizontal, 4).frame(maxWidth: .infinity)
                }
            }
        }
        .padding(.bottom, 4).scene(inset: 8)
    }
}

/// As many on a line as fit.
private struct Wrap: Layout {
    let isCentered: Bool
    private static let space: CGFloat = 6

    private func lines(_ width: CGFloat, _ subviews: Subviews) -> [(items: [(Int, CGSize)], width: CGFloat)] {
        var lines: [(items: [(Int, CGSize)], width: CGFloat)] = []
        for (index, view) in subviews.enumerated() {
            let ideal = view.sizeThatFits(.unspecified), size = CGSize(width: min(ideal.width, width), height: ideal.height)
            if let last = lines.last, last.width + Self.space + size.width <= width {
                lines[lines.count - 1] = (last.items + [(index, size)], last.width + Self.space + size.width)
            } else { lines.append(([(index, size)], size.width)) }
        }
        return lines
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 340, all = lines(width, subviews)
        return CGSize(width: width, height: all.reduce(0) { $0 + ($1.items.map(\.1.height).max() ?? 0) } + Self.space * CGFloat(max(0, all.count - 1)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for line in lines(bounds.width, subviews) {
            var x = isCentered ? bounds.midX - line.width / 2 : bounds.minX
            for (index, size) in line.items {
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + Self.space
            }
            y += (line.items.map(\.1.height).max() ?? 0) + Self.space
        }
    }
}

private struct ChoicesPiece: View {
    let choices: [String]
    let pick: ((String) -> Void)?

    var body: some View {
        HStack(spacing: 8) {
            ForEach(Array(choices.enumerated()), id: \.offset) { index, choice in WideButton(choice, isMain: index == 0) { pick?(choice) } }
        }
        .disabled(pick == nil).opacity(pick == nil ? 0.5 : 1).padding(.horizontal, -PanelColumns.answer)
    }
}

// MARK: Coming into being

/// A piece comes into focus where it stays. Those that arrive together do it one just after another.
private struct Forming<Content: View>: View {
    let order: Int
    private let content: Content
    @State private var isThere: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(order: Int, isThere: Bool, @ViewBuilder content: () -> Content) {
        self.order = order
        self.content = content()
        _isThere = State(initialValue: isThere)
    }

    var body: some View {
        content
            .blur(radius: isThere || reduceMotion ? 0 : 14)
            .opacity(isThere ? 1 : 0)
            .scaleEffect(isThere || reduceMotion ? 1 : 0.98)
            .onAppear { if !isThere { withAnimation(.smooth(duration: 0.65).delay(min(0.3, Double(order) * 0.08))) { isThere = true } } }
    }
}
