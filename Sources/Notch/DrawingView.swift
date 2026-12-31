import Charts
import NotchCore
import SwiftUI

/// Draws an answer. The pieces are macOS's own, in the panel's two columns, straight on the glass.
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
        VStack(spacing: 18) {
            ForEach(Array(drawing.pieces.enumerated()), id: \.offset) { index, piece in
                Forming(order: index, isThere: isOld) { PieceView(piece: piece, isCentered: isCentered, pick: pick).equatable() }
            }
        }
        .padding(.horizontal, PanelColumns.inset)
        .frame(maxWidth: .infinity)
    }
}

private struct PieceView: View, Equatable {
    let piece: Drawing.Piece
    let isCentered: Bool
    let pick: ((String) -> Void)?

    private var side: Alignment { isCentered ? .center : .leading }

    /// What's there stays as it is while more is written below it.
    nonisolated static func == (old: Self, new: Self) -> Bool { old.piece == new.piece && old.isCentered == new.isCentered && (old.pick == nil) == (new.pick == nil) }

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
        case .path(let places): PathPiece(places: places, side: side)
        case .rows(let rows): Lines(rows) { row in Line(title: row.title, detail: row.detail, end: row.end) }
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
        case .events(let events): EventsPiece(events: events)
        case .people(let people):
            Lines(people) { person in
                HStack(spacing: 10) {
                    Text(person.title.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined().uppercased()).font(.caption.weight(.semibold))
                        .frame(width: 28, height: 28).background(.white.opacity(0.16), in: Circle()).accessibilityHidden(true)
                    Line(title: person.title, detail: person.detail, end: person.end)
                }
            }
        case .table(let lines): TablePiece(lines: lines)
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
        case .countdown(let date, let label): CountdownPiece(date: date, label: label, side: side)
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
        case .everyday(let piece): EverydayView(piece: piece)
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
    private func color(_ change: String) -> Color { change.hasPrefix("+") ? .green : .secondary }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ForEach(Array(stats.enumerated()), id: \.offset) { _, stat in
                VStack(alignment: isCentered ? .center : .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        // One number on its own is the whole answer.
                        Text(stat.value).font(stats.count == 1 ? .system(size: 34, weight: .semibold) : .title.weight(.semibold)).monospacedDigit().minimumScaleFactor(0.5)
                        if !stat.change.isEmpty { Text(stat.change).font(.callout.weight(.medium)).foregroundStyle(color(stat.change)).fixedSize() }
                    }
                    if !stat.label.isEmpty { Text(stat.label).font(.callout).foregroundStyle(.secondary) }
                }
                .lineLimit(1).frame(maxWidth: .infinity, alignment: isCentered ? .center : .leading)
            }
        }
    }
}

private struct ChartPiece: View {
    let points: [Drawing.Point]
    let isLine: Bool

    var body: some View {
        let top = points.indices.max { points[$0].value < points[$1].value } ?? 0, least = points.map(\.value).min() ?? 0
        let bottom = isLine ? least : min(0, least), high = isLine ? points[top].value : max(0, points[top].value), room = max(high - bottom, 0.001)
        Chart(Array(points.enumerated()), id: \.offset) { index, point in
            if isLine {
                AreaMark(x: .value("", index), yStart: .value("", bottom - room * 0.15), yEnd: .value("", point.value))
                    .foregroundStyle(LinearGradient(colors: [.white.opacity(0.22), .clear], startPoint: .top, endPoint: .bottom)).interpolationMethod(.monotone)
                LineMark(x: .value("", index), y: .value("", point.value)).foregroundStyle(.white).lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round)).interpolationMethod(.monotone)
                if index == points.count - 1 { PointMark(x: .value("", index), y: .value("", point.value)).foregroundStyle(.white).symbolSize(36).annotation(position: .top, spacing: 4, overflowResolution: .init(x: .fit(to: .chart))) { number(point) } }
            } else {
                BarMark(x: .value("", index), y: .value("", point.value), width: .fixed(min(34, 200 / CGFloat(points.count)))).cornerRadius(4).foregroundStyle(.white.opacity(index == top ? 1 : 0.32))
                    .annotation(position: .top, spacing: 4) { if index == top { number(point) } }
            }
        }
        .chartYAxis(.hidden)
        .chartXScale(domain: isLine ? -0.15...Double(points.count) - 0.75 : -0.5...Double(points.count) - 0.5)
        .chartYScale(domain: (isLine ? bottom - room * 0.15 : bottom)...(high + room * 0.28))
        .chartXAxis {
            AxisMarks(values: points.count > 8 ? [0, points.count - 1] : Array(points.indices)) { mark in
                AxisValueLabel(anchor: .top) { if let index = mark.as(Int.self), points.indices.contains(index) { Text(points[index].label).font(.caption).lineLimit(1).foregroundStyle(index == top && !isLine ? .primary : .secondary) } }
            }
        }
        .frame(height: 104)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(points.map { "\($0.label) \($0.text)" }.joined(separator: ", "))
    }

    private func number(_ point: Drawing.Point) -> some View { Text(point.text).font(.callout.weight(.semibold)).monospacedDigit().foregroundStyle(.white) }
}

/// Parts of a whole, with their names beside them.
private struct SharePiece: View {
    let points: [Drawing.Point]

    /// Blue, lighter for every part, like the light.
    private func color(_ index: Int) -> Color {
        let step = Double(index) / Double(max(1, points.count - 1))
        return Color(hue: 0.6 - 0.05 * step, saturation: 0.85 - 0.72 * step, brightness: 1)
    }

    var body: some View {
        let all = points.reduce(0) { $0 + $1.value }
        HStack(spacing: 22) {
            Chart(Array(points.enumerated()), id: \.offset) { index, point in
                SectorMark(angle: .value("", point.value), innerRadius: .ratio(0.64), angularInset: 1.2).cornerRadius(3).foregroundStyle(color(index))
            }
            .chartLegend(.hidden)
            .frame(width: 104, height: 104)
            VStack(spacing: 6) {
                ForEach(Array(points.enumerated()), id: \.offset) { index, point in
                    HStack(spacing: 8) {
                        Circle().fill(color(index)).frame(width: 8, height: 8)
                        Text(point.label).lineLimit(1)
                        Spacer(minLength: 6)
                        Text(point.value / max(all, 0.001), format: .percent.precision(.fractionLength(0))).foregroundStyle(.secondary).monospacedDigit()
                    }
                }
            }
            .font(.callout)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(points.map { "\($0.label) \($0.text)" }.joined(separator: ", "))
    }
}

private struct RankPiece: View {
    let points: [Drawing.Point]

    var body: some View {
        let most = max(points.map(\.value).max() ?? 1, 0.001)
        VStack(spacing: 9) {
            ForEach(Array(points.enumerated()), id: \.offset) { _, point in
                VStack(spacing: 5) {
                    HStack { Text(point.label).lineLimit(1); Spacer(); Text(point.text).foregroundStyle(.secondary).monospacedDigit() }.font(.callout.weight(.medium))
                    Meter(value: point.value / most, isMain: point.value == most)
                }
            }
        }
    }
}

/// macOS draws its own in grey wherever the window isn't the active one, and the notch never is.
struct Meter: View {
    let value: Double
    var isMain = true

    var body: some View {
        Capsule().fill(.white.opacity(0.14)).frame(height: 5)
            .overlay(alignment: .leading) { GeometryReader { Capsule().fill(.white.opacity(isMain ? 1 : 0.5)).frame(width: max(5, $0.size.width * min(1, max(0, value)))) } }
    }
}

private struct RingsPiece: View {
    let rings: [Drawing.Point]

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ForEach(Array(rings.enumerated()), id: \.offset) { _, ring in
                VStack(spacing: 8) {
                    ZStack {
                        Circle().stroke(.white.opacity(0.14), lineWidth: 7)
                        Circle().trim(from: 0, to: max(0.01, ring.value)).stroke(.white, style: StrokeStyle(lineWidth: 7, lineCap: .round)).rotationEffect(.degrees(-90))
                        Text(ring.text).font(.callout.weight(.semibold)).monospacedDigit().minimumScaleFactor(0.6).padding(.horizontal, 10)
                    }
                    .frame(width: 68, height: 68)
                    if !ring.label.isEmpty { Text(ring.label).font(.callout).foregroundStyle(.secondary) }
                }
                .lineLimit(1).frame(maxWidth: .infinity)
            }
        }
        .padding(.top, 3)
    }
}

private struct ProgressPiece: View {
    let value: Double
    let label: String

    var body: some View {
        VStack(spacing: 7) {
            HStack { Text(label).fontWeight(.medium).lineLimit(1); Spacer(); Text(value, format: .percent.precision(.fractionLength(0))).foregroundStyle(.secondary).monospacedDigit() }
            Meter(value: value)
        }
        .font(.body)
    }
}

/// Each name is under its mark, and the first and last are as far from the edges as from each other.
private struct StepsPiece: View {
    let steps: [String]
    let now: Int

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                VStack(spacing: 7) {
                    HStack(spacing: 5) {
                        line(index > 0, isDone: index <= now)
                        Group {
                            if index < now { Image(systemName: "checkmark.circle.fill").foregroundStyle(.white) }
                            else if index == now { Image(systemName: "circle.inset.filled").foregroundStyle(.white) }
                            else { Image(systemName: "circle").foregroundStyle(.white.opacity(0.35)) }
                        }
                        .font(.system(size: 15)).frame(width: 16, height: 16)
                        line(index < steps.count - 1, isDone: index < now)
                    }
                    Text(step).font(.callout.weight(index == now ? .semibold : .regular)).foregroundStyle(index == now ? .primary : .secondary)
                        .lineLimit(2).multilineTextAlignment(.center).minimumScaleFactor(0.85).padding(.horizontal, 3)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(now < steps.count ? "\(steps[now]), step \(now + 1) of \(steps.count)" : "All done")
    }

    private func line(_ isShown: Bool, isDone: Bool) -> some View { Capsule().fill(.white.opacity(!isShown ? 0 : isDone ? 0.8 : 0.2)).frame(height: 1.5) }
}

private struct PathPiece: View {
    let places: [String], side: Alignment

    var body: some View {
        HStack(spacing: 8) {
            ForEach(Array(places.enumerated()), id: \.offset) { index, place in
                if index > 0 { Image(systemName: "arrow.right").font(.caption.weight(.semibold)).foregroundStyle(.secondary).accessibilityLabel("to") }
                Text(place).font(.body.weight(.medium)).lineLimit(2).multilineTextAlignment(.center).minimumScaleFactor(0.8)
            }
        }
        .frame(maxWidth: .infinity, alignment: side)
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
        HStack(alignment: .top, spacing: 4) {
            ForEach(Array(days.enumerated()), id: \.offset) { _, day in
                VStack(spacing: 7) {
                    Text(day.name).font(.callout).foregroundStyle(.secondary)
                    if let symbol = day.symbol { Image(systemName: symbol).symbolRenderingMode(.multicolor).font(.system(size: 18)).frame(height: 22).accessibilityHidden(true) }
                    Text(day.value).font(.body.weight(.semibold))
                    if !day.low.isEmpty { Text(day.low).font(.callout).foregroundStyle(.secondary) }
                }
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.7).frame(maxWidth: .infinity)
            }
        }
    }
}

private struct CountdownPiece: View {
    let date: Date, label: String, side: Alignment

    var body: some View {
        VStack(alignment: side.horizontal, spacing: 2) {
            // Only moves as often as what it says does.
            TimelineView(.periodic(from: date, by: abs(date.timeIntervalSinceNow) < 86400 ? 1 : 3600)) { context in
                Text(Self.left(date.timeIntervalSince(context.date))).font(.system(size: 34, weight: .semibold)).monospacedDigit().minimumScaleFactor(0.6).lineLimit(1)
            }
            if !label.isEmpty { Text(label).font(.callout).foregroundStyle(.secondary).lineLimit(1) }
        }
        .frame(maxWidth: .infinity, alignment: side)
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
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(tone == .info ? .white.opacity(0.1) : color.opacity(0.16), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .modifier(OutToButtons(from: 0))
    }
}

/// Buttons and boxes reach as far as the field does.
struct OutToButtons: ViewModifier {
    var from = PanelColumns.button
    func body(content: Content) -> some View { content.padding(.horizontal, from - PanelColumns.inset) }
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
        .padding(.leading, 12).padding(.trailing, 6).padding(.vertical, 6)
        .background(.black.opacity(0.3), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .modifier(OutToButtons(from: 0))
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
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(.white.opacity(isHovered ? 0.17 : 0.1), in: RoundedRectangle(cornerRadius: 14, style: .continuous)).contentShape(Rectangle())
        }
        .buttonStyle(PressedButton())
        .onHover { isHovered = $0 }
        .modifier(OutToButtons(from: 0))
    }
}

private struct ColorsPiece: View {
    let colors: [Drawing.Swatch]

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            ForEach(Array(colors.enumerated()), id: \.offset) { _, swatch in
                VStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color(.sRGB, red: Double(swatch.hex >> 16 & 0xFF) / 255, green: Double(swatch.hex >> 8 & 0xFF) / 255, blue: Double(swatch.hex & 0xFF) / 255))
                        .overlay { RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.white.opacity(0.2)) }.frame(height: 40)
                    if !swatch.name.isEmpty { Text(swatch.name).font(.callout.weight(.medium)) }
                    Text(String(format: "#%06X", swatch.hex)).font(.caption).foregroundStyle(.secondary).monospaced()
                }
                .lineLimit(1).minimumScaleFactor(0.7).frame(maxWidth: 110)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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
        .disabled(pick == nil).opacity(pick == nil ? 0.5 : 1)
        .modifier(OutToButtons())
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
