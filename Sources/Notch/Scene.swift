import SwiftUI

/// What the drawn pieces share. Each is one small instrument on a card. The card's color comes from what it's about, numbers are white,
/// and the words beside them have the card's own tint, in the same size. Where it is now is a bead of glass, and where it's going is a dot.
/// Everything is drawn once, without blurs, so a card costs nothing while it's just there.
struct Hue: Equatable {
    var top: Color, bottom: Color, tint: Color

    private init(_ top: (Double, Double, Double), _ bottom: (Double, Double, Double), _ tint: (Double, Double)) {
        self.top = Color(hue: top.0, saturation: top.1, brightness: top.2)
        self.bottom = Color(hue: bottom.0, saturation: bottom.1, brightness: bottom.2)
        self.tint = Color(hue: tint.0, saturation: tint.1, brightness: 1)
    }

    private init(glass: Double) { (top, bottom, tint) = (.white.opacity(glass), .white.opacity(glass * 0.8), .white.opacity(0.6)) }

    static let night = Hue((0.665, 0.72, 0.26), (0.745, 0.52, 0.46), (0.7, 0.28)), day = Hue((0.6, 0.8, 0.62), (0.555, 0.72, 0.6), (0.53, 0.3)), dusk = Hue((0.7, 0.62, 0.34), (0.95, 0.52, 0.54), (0.93, 0.26))
    static let grey = Hue((0.6, 0.28, 0.3), (0.58, 0.3, 0.44), (0.57, 0.16)), rain = Hue((0.61, 0.45, 0.27), (0.58, 0.48, 0.45), (0.55, 0.28)), snow = Hue((0.59, 0.42, 0.42), (0.57, 0.3, 0.54), (0.55, 0.16))
    static let storm = Hue((0.7, 0.42, 0.18), (0.68, 0.36, 0.38), (0.68, 0.22)), ember = Hue((0.01, 0.84, 0.46), (0.075, 0.86, 0.52), (0.085, 0.42)), leaf = Hue((0.4, 0.62, 0.24), (0.4, 0.62, 0.38), (0.41, 0.42))
    static let sea = Hue((0.6, 0.88, 0.56), (0.525, 0.88, 0.46), (0.49, 0.42)), violet = Hue((0.72, 0.6, 0.36), (0.77, 0.52, 0.5), (0.75, 0.24)), message = Hue((0.59, 0.78, 0.8), (0.6, 0.86, 0.68), (0.56, 0.24))
    /// The panel's own glass, for what has no color of its own.
    static let plain = Hue(glass: 0.09)

    func tinted(_ tint: Color) -> Hue { var hue = self; hue.tint = tint; return hue }

    /// The sky at an hour, in minutes from midnight.
    static func sky(at minutes: Int) -> Hue {
        switch minutes { case 300..<450, 1020..<1170: .dusk; case 450..<1020: .day; default: .night }
    }

    /// The sky in a weather's symbol.
    static func sky(_ symbol: String?) -> Hue {
        guard let symbol else { return .grey }
        if symbol.contains("bolt") { return .storm }
        if symbol.contains("snow") { return .snow }
        if symbol.contains("rain") || symbol.contains("drizzle") { return .rain }
        if symbol.contains("moon") { return .night }
        return symbol.contains("sun") ? .day : .grey
    }
}

enum Say {
    static let main = Font.system(size: 17, weight: .semibold), small = Font.system(size: 13, weight: .medium)
    static func big(_ size: CGFloat = 40) -> Font { .system(size: size, weight: .semibold) }
}

/// "2 h 39 min" with white numbers and tinted words. Without a number, all of it is what it says.
func said(_ text: String, _ tint: Color) -> Text {
    guard text.contains(where: \.isNumber) else { return Text(text) }
    var whole = AttributedString()
    for (index, word) in text.split(separator: " ").enumerated() {
        var part = AttributedString((index > 0 ? " " : "") + word)
        if !word.contains(where: \.isNumber) { part.foregroundColor = tint }
        whole += part
    }
    return Text(whole)
}

extension View {
    /// Puts it on a card as wide as the panel's fields, equally far from all four sides.
    func scene(_ hue: Hue = .plain, inset: CGFloat = PanelColumns.answer) -> some View { scene(hue, inset: inset) { EmptyView() } }

    func scene<Art: View>(_ hue: Hue, inset: CGFloat = PanelColumns.answer, @ViewBuilder art: () -> Art) -> some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        return foregroundStyle(.white).padding(inset).frame(maxWidth: .infinity)
            .background { ZStack { LinearGradient(colors: [hue.top, hue.bottom], startPoint: .top, endPoint: .bottom); art() }.clipShape(shape).accessibilityHidden(true) }
            // Light catches the edge, most of all at the top.
            .overlay { shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.24), .white.opacity(0.07)], startPoint: .top, endPoint: .bottom), lineWidth: 1).allowsHitTesting(false) }
            .padding(.horizontal, -PanelColumns.answer)
    }
}

/// Light coming from a point of a card.
struct Glow: View {
    let color: Color
    var at: UnitPoint = .bottom
    var size: CGFloat = 170

    init(_ color: Color, at: UnitPoint = .bottom, size: CGFloat = 170) { (self.color, self.at, self.size) = (color, at, size) }
    var body: some View { RadialGradient(colors: [color, color.opacity(0.45), color.opacity(0.12), .clear], center: at, startRadius: 0, endRadius: size) }
}

/// Where it is now.
struct Bead: View {
    var symbol: String?
    var color: Color = .blue
    var width: CGFloat = 40, height: CGFloat = 40

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: min(width, height) * (width == height ? 0.5 : 0.36), style: .continuous)
        ZStack {
            shape.fill(color.mix(.black, 0.25))
            // Light gathers at the bottom of glass.
            shape.fill(RadialGradient(colors: [.white.opacity(0.6), .white.opacity(0.16), .clear], center: .init(x: 0.3, y: 1), startRadius: 0, endRadius: height * 0.75))
            shape.fill(LinearGradient(colors: [.white.opacity(0.2), .clear], startPoint: .top, endPoint: .center))
            shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.75), .white.opacity(0.2), .white.opacity(0.45)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
            if let symbol { Image(systemName: symbol).font(.system(size: height * 0.42, weight: .semibold)).foregroundStyle(.white) }
        }
        .frame(width: width, height: height).shadow(color: .black.opacity(0.3), radius: 6, y: 3).accessibilityHidden(true)
    }
}

extension Color {
    func mix(_ other: NSColor, _ part: Double) -> Color { Color(nsColor: NSColor(self).usingColorSpace(.sRGB)?.blended(withFraction: part, of: other) ?? NSColor(self)) }
}

/// Where it's going.
struct Goal: View {
    var color: Color = .white
    var body: some View { Circle().fill(color).frame(width: 7, height: 7).accessibilityHidden(true) }
}

/// Part of a wide circle over a card, from its left to its right.
struct Arch: Shape {
    /// How far below the top it peaks, and how much lower its ends are.
    var top: CGFloat, rise: CGFloat
    /// How far beyond the card it goes on, or stops before its sides.
    var beyond: CGFloat = 0
    var from: CGFloat = 0, to: CGFloat = 1

    private func circle(_ width: CGFloat) -> (center: CGPoint, radius: CGFloat, half: Double) {
        let half = max(1, width / 2 + beyond), radius = (half * half + rise * rise) / (2 * rise), turn = asin(min(1, Double(half / radius)))
        return (CGPoint(x: width / 2, y: top + radius), radius, rise > half ? .pi - turn : turn)
    }

    func path(in area: CGRect) -> Path {
        let (center, radius, half) = circle(area.width)
        return Path { $0.addArc(center: center, radius: radius, startAngle: .radians(-.pi / 2 - half + 2 * half * from), endAngle: .radians(-.pi / 2 - half + 2 * half * to), clockwise: false) }
    }

    func point(_ part: CGFloat, width: CGFloat) -> CGPoint {
        let (center, radius, half) = circle(width), angle = -half + 2 * half * part
        return CGPoint(x: center.x + radius * sin(angle), y: center.y - radius * cos(angle))
    }

    /// Which way it goes there.
    func turn(_ part: CGFloat, width: CGFloat) -> Angle { let half = circle(width).half; return .radians(-half + 2 * half * part) }
    func length(_ width: CGFloat) -> CGFloat { let (_, radius, half) = circle(width); return radius * 2 * half }
    func part(_ from: CGFloat, _ to: CGFloat) -> Arch { var arch = self; (arch.from, arch.to) = (from, to); return arch }
}

/// Capsules beside each other, melted together in the middle.
struct Lobes: Shape {
    var count: Int
    var gap: CGFloat = 5
    /// Which are joined to the next one. All of them, if it doesn't say.
    var links: [Bool]?
    var corner: CGFloat = 26

    static func width(_ count: Int, _ gap: CGFloat, in width: CGFloat) -> CGFloat { (width - gap * CGFloat(count - 1)) / CGFloat(max(1, count)) }

    func path(in area: CGRect) -> Path {
        guard count > 0, area.width > 0, area.height > 0 else { return Path() }
        let width = Self.width(count, gap, in: area.width), radius = min(corner, width / 2, area.height / 2), neck = min(area.height * 0.26, 34)
        var path = Path()
        for index in 0..<count {
            let x = area.minX + CGFloat(index) * (width + gap)
            path = path.union(Path(roundedRect: CGRect(x: x, y: area.minY, width: width, height: area.height), cornerRadius: radius, style: .continuous))
            guard index < count - 1, links?[index] ?? true else { continue }
            // The gap between them ends in a round tip above and below.
            let bridge = CGRect(x: x + width - 1, y: area.midY - neck / 2, width: gap + 2, height: neck)
            let tips = Path { tip in for y in [bridge.minY, bridge.maxY] { tip.addEllipse(in: CGRect(x: x + width, y: y - gap / 2, width: gap, height: gap)) } }
            path = path.union(Path(bridge).subtracting(tips))
        }
        return path
    }
}

/// Things of one kind in a row of joined capsules. `now` is outlined.
struct LobeRow<Item, Content: View>: View {
    let items: [Item]
    var now: Int?
    var links: [Bool]?
    var gap: CGFloat = 5
    var fill: Color = .black.opacity(0.24)
    let height: CGFloat
    @ViewBuilder let content: (Int, Item) -> Content

    var body: some View {
        HStack(spacing: gap) { ForEach(items.indices, id: \.self) { content($0, items[$0]).frame(maxWidth: .infinity).frame(height: height) } }
            .background {
                Lobes(count: items.count, gap: gap, links: links).fill(fill)
                GeometryReader { place in
                    if let now, items.indices.contains(now) {
                        let width = Lobes.width(items.count, gap, in: place.size.width), shape = RoundedRectangle(cornerRadius: min(26, width / 2, height / 2), style: .continuous)
                        shape.fill(.white.opacity(0.1)).overlay { shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.95), .white.opacity(0.35), .white.opacity(0.95)], startPoint: .top, endPoint: .bottom), lineWidth: 1.5) }
                            .frame(width: width).offset(x: (width + gap) * CGFloat(now))
                    }
                }
            }
    }
}

/// A way with a bead on it: lit behind, dark ahead, and a dot where it ends.
struct Track: View {
    let value: Double
    var color: Color
    var symbol: String?
    var height: CGFloat = 44
    /// Stops along the way.
    var steps = 0

    var body: some View {
        GeometryReader { place in
            let bead = height * (symbol == nil ? 0.62 : 1.3), inset: CGFloat = symbol == nil ? height * 0.19 : 5, room = place.size.width - bead - inset * 2, x = inset + bead / 2 + room * min(1, max(0, value))
            ZStack(alignment: .leading) {
                Capsule().fill(.black.opacity(0.26))
                // What's behind it glows, and the light runs a little ahead.
                Capsule().fill(LinearGradient(stops: [.init(color: color.opacity(0.95), location: 0), .init(color: color.opacity(0.75), location: 0.55), .init(color: color.opacity(0), location: 1)], startPoint: .leading, endPoint: .trailing))
                    .frame(width: min(place.size.width, x + bead * 0.5 + 60)).clipShape(Capsule())
                if steps > 1 {
                    ForEach(1..<steps, id: \.self) { step in
                        let spot = inset + bead / 2 + room * CGFloat(step) / CGFloat(steps)
                        if abs(spot - x) > bead / 2 + 6 { Circle().fill(.white.opacity(0.5)).frame(width: 4, height: 4).position(x: spot, y: height / 2) }
                    }
                }
                if value < 0.92 { Goal(color: color.mix(.white, 0.5)).position(x: place.size.width - height / 2, y: height / 2) }
                Bead(symbol: symbol, color: color, width: bead, height: height - inset * 2).position(x: x, y: height / 2)
            }
        }
        .frame(height: height).accessibilityHidden(true)
    }
}

/// A band filled as far as it goes, with what it says on top of it.
struct Band: View {
    let title: String, end: String
    let value: Double
    var color: Color
    var tint: Color = .white.opacity(0.75)

    var body: some View {
        HStack(spacing: 10) {
            Text(title).foregroundStyle(.white)
            Spacer(minLength: 0)
            said(end, tint).monospacedDigit().foregroundStyle(.white).layoutPriority(1)
        }
        .font(Say.small.weight(.semibold)).lineLimit(1).padding(.horizontal, 12).frame(height: 36)
        .background {
            GeometryReader { place in
                Rectangle().fill(.white.opacity(0.07))
                Rectangle().fill(LinearGradient(colors: [color.opacity(0.35), color.opacity(0.75)], startPoint: .leading, endPoint: .trailing))
                    .overlay(alignment: .trailing) { Rectangle().fill(color.mix(.white, 0.55)).frame(width: 2) }
                    .frame(width: max(2, place.size.width * min(1, max(0, value))))
            }
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .accessibilityElement(children: .combine)
    }
}

/// How something went, over the whole width.
struct Course: Shape {
    let values: [Double]
    var isClosed = false

    static func points(_ values: [Double], in area: CGRect) -> [CGPoint] {
        guard values.count > 1, let least = values.min(), let most = values.max() else { return [] }
        let room = max(most - least, 0.0001)
        return values.enumerated().map { CGPoint(x: area.minX + area.width * CGFloat($0) / CGFloat(values.count - 1), y: area.maxY - area.height * CGFloat(($1 - least) / room)) }
    }

    func path(in area: CGRect) -> Path {
        let points = Self.points(values, in: area)
        guard let first = points.first, let last = points.last else { return Path() }
        return Path { path in
            path.move(to: first)
            for (old, new) in zip(points, points.dropFirst()) {
                let middle = (old.x + new.x) / 2
                path.addCurve(to: new, control1: CGPoint(x: middle, y: old.y), control2: CGPoint(x: middle, y: new.y))
            }
            if isClosed { path.addLine(to: CGPoint(x: last.x + 60, y: last.y)); path.addLine(to: CGPoint(x: last.x + 60, y: area.maxY + 400)); path.addLine(to: CGPoint(x: first.x, y: area.maxY + 400)); path.closeSubpath() }
        }
    }
}

/// Rain, snow or stars, always in the same places.
struct Weathering: View {
    enum Kind { case rain, snow, stars }
    let kind: Kind

    static func kind(_ symbol: String?) -> Kind? {
        guard let symbol else { return nil }
        if symbol.contains("snow") { return .snow }
        if symbol.contains("rain") || symbol.contains("drizzle") { return .rain }
        return symbol.contains("moon") ? .stars : nil
    }

    var body: some View {
        Canvas { context, size in
            var seed: UInt64 = 7
            func next() -> CGFloat { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return CGFloat(seed >> 40) / CGFloat(1 << 24) }
            for _ in 0..<(kind == .rain ? 46 : 38) {
                let x = next() * size.width, y = next() * size.height, near = next()
                switch kind {
                case .rain:
                    let line = Path { $0.move(to: CGPoint(x: x, y: y)); $0.addLine(to: CGPoint(x: x - 4 - 3 * near, y: y + 12 + 10 * near)) }
                    context.stroke(line, with: .linearGradient(Gradient(colors: [.white.opacity(0), .white.opacity(0.1 + 0.16 * near)]), startPoint: CGPoint(x: x, y: y), endPoint: CGPoint(x: x - 5, y: y + 20)), style: StrokeStyle(lineWidth: 1.2, lineCap: .round))
                case .snow: let wide = 1.5 + 2.5 * near; context.fill(Path(ellipseIn: CGRect(x: x, y: y, width: wide, height: wide)), with: .color(.white.opacity(0.15 + 0.4 * near)))
                case .stars: let wide = 0.8 + 1.2 * near; context.fill(Path(ellipseIn: CGRect(x: x, y: y * 0.75, width: wide, height: wide)), with: .color(.white.opacity(0.15 + 0.5 * near)))
                }
            }
        }
    }
}
