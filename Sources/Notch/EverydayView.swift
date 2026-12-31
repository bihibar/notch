import AVFoundation
import NotchCore
import SwiftUI

/// Draws the everyday pieces, each as an instrument of its own on a card. `Scene` has what they share.
struct EverydayView: View {
    let piece: Everyday
    /// The weather it belongs to, so the hours are under the same sky.
    var sky: String?

    var body: some View {
        switch piece {
        case .weather(let weather): WeatherPiece(weather: weather)
        case .hours(let hours): HoursPiece(hours: hours, sky: sky)
        case .forecast(let days): ForecastPiece(days: days)
        case .sun(let rise, let set, let zone): SunPiece(rise: rise, set: set, zone: TimeZone(identifier: zone) ?? .current)
        case .scale(let spot, let value, let label, let word): ScalePiece(spot: spot, value: value, label: label, word: word)
        case .flight(let flight): FlightPiece(flight: flight)
        case .trip(let trip): TripPiece(trip: trip)
        case .places(let places): PlacesPiece(places: places)
        case .parcel(let parcel): ParcelPiece(parcel: parcel)
        case .recipe(let title, let facts):
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 22, weight: .semibold)).lineLimit(2)
                said(facts.joined(separator: " · "), Hue.ember.tint).font(Say.small).lineLimit(1).minimumScaleFactor(0.7)
            }
            .padding(.trailing, 64).frame(maxWidth: .infinity, alignment: .leading)
            .scene(.ember) { Glow(.orange.opacity(0.7), at: .bottomTrailing, size: 190); Backdrop(symbol: "fork.knife") }
        case .ingredients(let all): IngredientsPiece(ingredients: all)
        case .nutrition(let energy, let parts): NutritionPiece(energy: energy, parts: parts)
        case .sleep(let from, let to): SleepPiece(from: from, to: to)
        case .streak(let count, let label, let days): StreakPiece(count: count, label: label, days: days)
        case .math(let question, let result):
            VStack(spacing: 2) {
                Text(question).font(Say.main).foregroundStyle(Hue.day.tint).lineLimit(2).multilineTextAlignment(.center)
                Text(result).font(Say.big(44)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.4).textSelection(.enabled)
            }
            .frame(maxWidth: .infinity).scene(.plain) { Glow(.blue.opacity(0.5), size: 200) }
        case .convert(let amounts): ConvertPiece(amounts: amounts)
        case .bill(let bill): BillPiece(bill: bill)
        case .budget(let budgets):
            VStack(spacing: 6) {
                ForEach(Array(budgets.enumerated()), id: \.offset) { _, budget in
                    let left = budget.limit - budget.spent
                    Band(title: budget.name, end: "\(Everyday.write(abs(left), budget.sign)) \(left < 0 ? "over" : "left")", value: budget.spent / budget.limit, color: left < 0 ? .orange : Color(hue: 0.41, saturation: 0.75, brightness: 0.72))
                }
            }
            .scene(inset: 8)
        case .price(let price): PricePiece(price: price)
        case .meaning(let meaning): MeaningPiece(meaning: meaning)
        case .translation(let translation): TranslationPiece(translation: translation)
        case .message(let to, let text): Takeaway(title: "To \(to)", text: text, detail: "", hue: .message)
        case .card(let question, let answer): CardPiece(question: question, answer: answer)
        case .work(let work): WorkPiece(work: work)
        case .match(let match): MatchPiece(match: match)
        case .clocks(let clocks): ClocksPiece(clocks: clocks)
        case .date(let date, let label): DatePiece(date: date, label: label)
        case .month(let month): MonthPiece(month: month).scene()
        case .weigh(let pros, let cons): WeighPiece(pros: pros, cons: cons)
        case .groups(let groups): GroupsPiece(groups: groups).scene()
        }
    }
}

// MARK: Shared

/// Small things to know, one after the other.
private struct Facts: View {
    let facts: [String]
    var tint: Color = .white.opacity(0.65)
    init(_ facts: [String], tint: Color = .white.opacity(0.65)) { (self.facts, self.tint) = (facts.filter { !$0.isEmpty }, tint) }

    var body: some View { if !facts.isEmpty { Text(facts.joined(separator: " · ")).font(Say.small).foregroundStyle(tint).monospacedDigit().lineLimit(1) } }
}

private struct StarCount: View {
    let value: Double
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "star.fill").font(.system(size: 10)).foregroundStyle(.yellow).accessibilityHidden(true)
            Text(value, format: .number.precision(.fractionLength(1))).font(Say.small.weight(.semibold)).monospacedDigit()
        }
        .accessibilityElement(children: .ignore).accessibilityLabel("\(value.formatted()) of 5 stars")
    }
}

/// What it's about, large and half in the light at the end of a card.
private struct Backdrop: View {
    let symbol: String
    var body: some View {
        Image(systemName: symbol).font(.system(size: 54, weight: .medium))
            .foregroundStyle(LinearGradient(colors: [.white.opacity(0.5), .white.opacity(0.08)], startPoint: .top, endPoint: .bottom))
            .frame(maxWidth: .infinity, alignment: .trailing).padding(.trailing, PanelColumns.answer)
    }
}

/// Green when it's going well, orange when it isn't, red when it's off. All light enough for any card.
private func tone(_ status: String) -> Color {
    let words = status.lowercased()
    if ["cancel", "lost", "failed", "closed"].contains(where: words.contains) { return Color(hue: 0.99, saturation: 0.42, brightness: 1) }
    if ["delay", "late", "wait", "held"].contains(where: words.contains) { return Color(hue: 0.1, saturation: 0.6, brightness: 1) }
    return ["on time", "early", "landed", "deliver", "boarding", "arrived", "open"].contains(where: words.contains) ? Color(hue: 0.38, saturation: 0.45, brightness: 1) : .white
}

private func clock(_ minutes: Int) -> String {
    let day = Calendar.current.startOfDay(for: Date()), time = Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: day) ?? day
    return time.formatted(date: .omitted, time: .shortened)
}

private func length(_ minutes: Int) -> String { minutes % 60 == 0 ? "\(minutes / 60) h" : minutes < 60 ? "\(minutes) min" : "\(minutes / 60) h \(minutes % 60) min" }

// MARK: Sky

/// The color of a temperature. More than any weather in Celsius is Fahrenheit.
private func warmth(_ value: Double, isFahrenheit: Bool) -> Color {
    let warmth = min(1, max(0, ((isFahrenheit ? (value - 32) / 1.8 : value) + 5) / 40))
    return Color(hue: 0.56 - 0.5 * warmth, saturation: 0.45 + 0.4 * warmth, brightness: 1)
}

private struct WeatherPiece: View {
    let weather: Everyday.Weather

    private func number(_ text: String) -> Double? { Double(text.filter { $0.isNumber || $0 == "-" || $0 == "." }.replacingOccurrences(of: "−", with: "-")) }

    var body: some View {
        let hue = Hue.sky(weather.symbol), isBright = weather.symbol?.contains("sun") == true
        VStack(spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: -2) {
                    Text(weather.place).font(Say.main)
                    Text(weather.now).font(.system(size: 56, weight: .medium)).monospacedDigit().padding(.leading, -3)
                }
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 6) {
                    if let symbol = weather.symbol { Image(systemName: symbol).symbolRenderingMode(.multicolor).font(.system(size: 40)).frame(height: 48).accessibilityHidden(true) }
                    Text(weather.sky).font(Say.main)
                }
            }
            // The day from its coldest to its warmest, and where it is now.
            if let low = number(weather.low), let high = number(weather.high), high > low {
                HStack(spacing: 10) {
                    Text(weather.low).foregroundStyle(hue.tint).accessibilityLabel("Low \(weather.low)")
                    let isFahrenheit = high > 55, now = number(weather.now).map { min(1, max(0, ($0 - low) / (high - low))) }
                    Capsule().fill(LinearGradient(colors: [warmth(low, isFahrenheit: isFahrenheit), warmth(high, isFahrenheit: isFahrenheit)], startPoint: .leading, endPoint: .trailing)).frame(height: 5)
                        .overlay { if let now { GeometryReader { place in Circle().fill(.white).stroke(hue.bottom, lineWidth: 3).frame(width: 13, height: 13).position(x: 6 + (place.size.width - 12) * now, y: 2.5) } } }
                    Text(weather.high).accessibilityLabel("High \(weather.high)")
                }
                .font(Say.main).monospacedDigit()
            }
        }
        .lineLimit(1).minimumScaleFactor(0.6).accessibilityElement(children: .combine)
        .scene(hue) {
            if isBright { Glow(Color(hue: 0.12, saturation: 0.3, brightness: 1).opacity(0.5), at: .init(x: 0.87, y: 0.24), size: 200) }
            if let kind = Weathering.kind(weather.symbol) { Weathering(kind: kind) }
        }
    }
}

/// Every hour is a capsule, and the rain stands in it as high as it's likely.
private struct HoursPiece: View {
    let hours: [Drawing.Day], sky: String?

    var body: some View {
        let hue = Hue.sky(sky ?? hours.first?.symbol), hasRain = hours.contains { !$0.low.isEmpty && $0.low != "0%" }
        LobeRow(items: hours, now: 0, height: hasRain ? 124 : 104) { index, hour in
            VStack(spacing: 0) {
                Text(hour.name).font(Say.small).foregroundStyle(index == 0 ? AnyShapeStyle(.white) : AnyShapeStyle(hue.tint))
                Group { if let symbol = hour.symbol { Image(systemName: symbol).symbolRenderingMode(.multicolor).font(.system(size: 19)) } else { Color.clear } }.frame(height: 40).accessibilityHidden(true)
                Text(hour.value).font(Say.main)
                if hasRain { Text(hour.low.isEmpty || hour.low == "0%" ? " " : hour.low).font(.system(size: 11, weight: .semibold)).foregroundStyle(hue.tint).accessibilityLabel("\(hour.low) chance of rain") }
            }
            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.6).padding(.horizontal, 4)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(alignment: .bottom) {
                let chance = (Double(hour.low.filter(\.isNumber)) ?? 0) / 100
                if hour.low.hasSuffix("%"), chance > 0 {
                    GeometryReader { place in
                        Rectangle().fill(LinearGradient(colors: [.cyan.opacity(0.3), .blue.opacity(0.34)], startPoint: .top, endPoint: .bottom))
                            // Never over the hour itself.
                            .frame(height: place.size.height * 0.74 * min(1, chance)).frame(maxHeight: .infinity, alignment: .bottom)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                }
            }
        }
        .scene(hue, inset: 8)
    }
}

private struct ForecastPiece: View {
    let days: [Everyday.Span]

    private func degrees(_ value: Double) -> String { "\(value.formatted(.number.precision(.fractionLength(0))))°" }

    var body: some View {
        let least = days.map(\.low).min() ?? 0, most = days.map(\.high).max() ?? 1, room = max(most - least, 1), isFahrenheit = most > 55
        let hue = Hue.sky(days.first?.symbol)
        Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
            ForEach(Array(days.enumerated()), id: \.offset) { index, day in
                GridRow {
                    Text(day.name).foregroundStyle(index == 0 ? AnyShapeStyle(.white) : AnyShapeStyle(hue.tint)).frame(minWidth: 44, alignment: .leading)
                    Group { if let symbol = day.symbol { Image(systemName: symbol).symbolRenderingMode(.multicolor).font(.system(size: 16)) } else { Color.clear } }.frame(width: 26, height: 22).accessibilityHidden(true)
                    Text(degrees(day.low)).foregroundStyle(hue.tint).frame(minWidth: 30, alignment: .trailing)
                    Capsule().fill(.black.opacity(0.22)).frame(height: 8).overlay {
                        GeometryReader { place in
                            Capsule().fill(LinearGradient(colors: [warmth(day.low, isFahrenheit: isFahrenheit), warmth(day.high, isFahrenheit: isFahrenheit)], startPoint: .leading, endPoint: .trailing))
                                .frame(width: max(8, place.size.width * (day.high - day.low) / room)).offset(x: min(place.size.width - 8, place.size.width * (day.low - least) / room))
                        }
                    }
                    Text(degrees(day.high)).frame(minWidth: 30, alignment: .trailing)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .font(.system(size: 15, weight: .semibold)).monospacedDigit().lineLimit(1).scene(hue)
    }
}

/// The sun's way over the day. At night it's the moon's, until the sun is back.
private struct SunPiece: View {
    let rise: Int, set: Int, zone: TimeZone

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let time = Calendar.current.dateComponents(in: zone, from: context.date), now = (time.hour ?? 0) * 60 + (time.minute ?? 0)
            let isUp = now >= rise && now < set, from = isUp ? rise : set, to = isUp ? set : rise, long = (to - from + 1440) % 1440, gone = (now - from + 1440) % 1440
            let part = Double(gone) / Double(max(1, long)), hue: Hue = isUp ? (part < 0.14 || part > 0.86 ? .dusk : .day) : .night, light = isUp ? Color(hue: 0.12, saturation: 0.75, brightness: 1) : Color(hue: 0.68, saturation: 0.6, brightness: 0.85)
            let arch = Arch(top: 38, rise: 74, beyond: 12), spot = 0.09 + 0.82 * part
            VStack {
                Spacer(minLength: 0)
                VStack(spacing: 0) {
                    Text(length(max(1, long - gone))).font(.system(size: 22, weight: .semibold))
                    Text(isUp ? "until sunset" : "until sunrise").font(Say.small).foregroundStyle(hue.tint)
                }
                .padding(.bottom, 4)
                HStack {
                    end(from, isUp ? "sunrise.fill" : "sunset.fill", hue)
                    Spacer()
                    end(to, isUp ? "sunset.fill" : "sunrise.fill", hue)
                }
            }
            .monospacedDigit().frame(height: 132)
            .scene(hue) {
                GeometryReader { place in
                    let bead = arch.point(spot, width: place.size.width)
                    if !isUp { Weathering(kind: .stars) }
                    Glow((isUp ? Color(hue: 0.11, saturation: 0.32, brightness: 1) : light).opacity(isUp ? 0.5 : 0.6), at: .init(x: bead.x / place.size.width, y: bead.y / place.size.height), size: 150)
                    arch.stroke(LinearGradient(colors: [.black.opacity(0.04), .black.opacity(0.2), .black.opacity(0.2), .black.opacity(0.04)], startPoint: .leading, endPoint: .trailing), style: StrokeStyle(lineWidth: 34))
                    arch.part(0, spot).stroke(LinearGradient(colors: [.white.opacity(0), .white.opacity(0.26)], startPoint: .leading, endPoint: .init(x: max(0.1, bead.x / place.size.width), y: 0.5)), style: StrokeStyle(lineWidth: 34))
                    if part < 0.88 { Goal(color: light.mix(.white, 0.3)).position(arch.point(0.91, width: place.size.width)) }
                    Bead(symbol: isUp ? "sun.max.fill" : "moon.fill", color: light.mix(.black, isUp ? 0.2 : 0)).position(bead)
                }
            }
        }
    }

    private func end(_ minutes: Int, _ symbol: String, _ hue: Hue) -> some View {
        HStack(spacing: 6) { Image(systemName: symbol).font(.system(size: 13, weight: .semibold)).foregroundStyle(hue.tint); Text(clock(minutes)).font(Say.main) }
            .accessibilityElement(children: .ignore).accessibilityLabel("\(symbol == "sunrise.fill" ? "Sunrise" : "Sunset") \(clock(minutes))")
    }
}

/// More is better for some things and worse for others, so only what's known to be bad for people goes from green to red.
private struct ScalePiece: View {
    let spot: Double, value: String, label: String, word: String

    private var isHarmful: Bool { let words = label.lowercased().split { !$0.isLetter }; return ["uv", "uvi", "air", "aqi", "pollen", "pollution", "risk", "noise", "pain", "stress"].contains { words.contains(Substring($0)) } }

    var body: some View {
        let colors: [Color] = isHarmful ? [0.36, 0.17, 0.1, 0, 0.85].map { Color(hue: $0, saturation: 0.85, brightness: 1) } : [Color(hue: 0.6, saturation: 0.75, brightness: 0.9), Color(hue: 0.52, saturation: 0.6, brightness: 1), .white]
        let place = spot * Double(colors.count - 1), index = min(colors.count - 2, Int(place)), color = colors[index].mix(NSColor(colors[index + 1]), place - Double(index))
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                if !label.isEmpty { Text(label).foregroundStyle(color) }
                Text(value).foregroundStyle(word.isEmpty ? .white : color).monospacedDigit()
            }
            .font(Say.main)
            Spacer(minLength: 0)
            Text(word.isEmpty ? " " : word).font(.system(size: 22, weight: .semibold))
        }
        .lineLimit(1).minimumScaleFactor(0.6).frame(maxWidth: .infinity).frame(height: 92).accessibilityElement(children: .combine)
        .scene(.plain) {
            GeometryReader { area in
                let arch = Arch(top: 56, rise: 24), at = 0.06 + 0.88 * spot, point = arch.point(at, width: area.size.width)
                Glow(color.opacity(0.34), at: .init(x: point.x / area.size.width, y: point.y / area.size.height), size: 130)
                arch.stroke(LinearGradient(colors: [colors[0].opacity(0)] + colors + [colors[colors.count - 1].opacity(0)], startPoint: .leading, endPoint: .trailing), style: StrokeStyle(lineWidth: 5))
                Bead(color: color, width: 22, height: 22).position(point)
            }
        }
    }
}

// MARK: Getting there

/// Under the sky it leaves in.
private struct FlightPiece: View {
    let flight: Everyday.Flight

    private func end(_ place: String, _ time: String, _ side: HorizontalAlignment, _ hue: Hue) -> some View {
        VStack(alignment: side, spacing: -1) {
            Text(place).font(.system(size: 24, weight: .semibold))
            if !time.isEmpty { Text(time).font(Say.main).foregroundStyle(hue.tint).monospacedDigit() }
        }
    }

    var body: some View {
        let words = flight.status.lowercased(), numbers = flight.leaves.split { !$0.isNumber }.compactMap { Int($0) }
        let hour = (numbers.first ?? 12) % 12 + (flight.leaves.lowercased().contains("p") || !flight.leaves.lowercased().contains("m") && (numbers.first ?? 0) >= 12 ? 12 : 0), hue = Hue.sky(at: hour * 60)
        // Only as far as the status says.
        let part = words.contains("landed") || words.contains("arrived") ? 0.86 : ["in the air", "in air", "en route", "departed", "flying"].contains(where: words.contains) ? 0.5 : 0.14
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            HStack(alignment: .bottom, spacing: 10) {
                end(flight.from, flight.leaves, .leading, hue)
                Spacer(minLength: 0)
                VStack(spacing: 1) {
                    if !flight.number.isEmpty { Text(flight.number).foregroundStyle(hue.tint) }
                    if !flight.status.isEmpty { Text(flight.status).foregroundStyle(tone(flight.status)) }
                }
                .font(Say.small.weight(.semibold)).padding(.bottom, 2)
                Spacer(minLength: 0)
                end(flight.to, flight.lands, .trailing, hue)
            }
        }
        .lineLimit(1).minimumScaleFactor(0.6).frame(height: 112).accessibilityElement(children: .combine)
        .scene(hue) {
            GeometryReader { place in
                let arch = Arch(top: 34, rise: 34, beyond: -20), spot = arch.point(part, width: place.size.width)
                if hue == .night { Weathering(kind: .stars) }
                Glow(.white.opacity(0.28), at: .init(x: spot.x / place.size.width, y: spot.y / place.size.height), size: 110)
                arch.stroke(.white.opacity(0.32), style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [0.1, 6]))
                arch.part(0, part).stroke(.white.opacity(0.9), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                Goal().position(arch.point(0, width: place.size.width))
                Goal(color: hue.tint).position(arch.point(1, width: place.size.width))
                Bead(color: hue.top.mix(.white, 0.15), width: 38, height: 38).overlay { Image(systemName: "airplane").font(.system(size: 17, weight: .semibold)).rotationEffect(arch.turn(part, width: place.size.width)) }.position(spot)
            }
        }
    }
}

/// The way there, on a map if it's known, and the button at its end.
private struct TripPiece: View {
    let trip: Everyday.Trip

    var body: some View {
        let isWalk = trip.symbol.contains("figure") || trip.symbol.contains("bicycle"), color: Color = isWalk ? Color(hue: 0.4, saturation: 0.8, brightness: 0.75) : .blue, map = Whereabouts.map(to: trip.to)
        VStack(alignment: .leading, spacing: 14) {
            if map != nil { Color.clear.frame(height: MapPicture.height + MapPicture.margin - PanelColumns.answer) }
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    said(trip.time, .white.opacity(0.65)).font(.system(size: 30, weight: .semibold))
                    Spacer(minLength: 0)
                    said(trip.detail, .white.opacity(0.65)).font(Say.main)
                }
                .monospacedDigit()
                HStack(spacing: 6) {
                    Text(trip.from).foregroundStyle(.white.opacity(0.65))
                    Image(systemName: "arrow.right").font(.system(size: 11, weight: .bold)).foregroundStyle(.white.opacity(0.65)).accessibilityLabel("to")
                    Text(trip.to)
                }
                .font(Say.main)
            }
            .lineLimit(1).minimumScaleFactor(0.6)
            if map == nil { Track(value: 0, color: color, symbol: trip.symbol) }
            WideButton("Directions") { Whereabouts.openDirections(to: trip.to, by: trip.symbol) }
        }
        .scene(.plain) { if let map { MapPicture(map: map) } else { Glow(color.opacity(0.35), at: .leading, size: 220) } }
    }
}

/// On a map, if it's known where they are, with the same numbers as in the list. Every line leads to Maps.
private struct PlacesPiece: View {
    let places: [Everyday.Place]

    var body: some View {
        let map = Whereabouts.map(of: places.map(\.name))
        VStack(spacing: 0) {
            if map != nil { Color.clear.frame(height: MapPicture.height) }
            ForEach(Array(places.enumerated()), id: \.offset) { index, place in Row(place: place, number: places.count > 1 ? index + 1 : nil) }
        }
        .scene(.plain, inset: 6) { if let map { MapPicture(map: map) } }
    }

    private struct Row: View {
        let place: Everyday.Place, number: Int?
        @State private var isHovered = false

        var body: some View {
            Button { Whereabouts.open(place.name) } label: {
                HStack(spacing: 10) {
                    Pin(number: number)
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 8) {
                            Text(place.name).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                            if let stars = place.stars { StarCount(value: stars).fixedSize() }
                        }
                        Facts([place.kind] + place.facts)
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "arrow.up.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(isHovered ? 1 : 0.5)).accessibilityHidden(true)
                }
                .padding(10).background(.white.opacity(isHovered ? 0.1 : 0), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .animation(.easeOut(duration: 0.12), value: isHovered).contentShape(Rectangle())
            }
            .buttonStyle(PressedButton()).onHover { isHovered = $0 }.help("Show in Maps")
        }
    }
}

/// The same on the map and in the list.
struct Pin: View {
    var number: Int?
    var body: some View {
        Bead(color: Color(hue: 0.99, saturation: 0.72, brightness: 0.95), width: 28, height: 28)
            .overlay { if let number { Text("\(number)").font(.system(size: 13, weight: .bold)).monospacedDigit() } else { Image(systemName: "mappin").font(.system(size: 13, weight: .bold)) } }.foregroundStyle(.white)
    }
}

private struct ParcelPiece: View {
    let parcel: Everyday.Parcel

    var body: some View {
        let color = Color(hue: 0.08, saturation: 0.85, brightness: 0.95), tint = Color(hue: 0.09, saturation: 0.4, brightness: 1)
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(parcel.title).font(Say.main)
                    if !parcel.status.isEmpty { Text(parcel.status).font(Say.small).foregroundStyle(tint) }
                }
                Spacer(minLength: 0)
                said(parcel.arrives, tint).font(Say.main).layoutPriority(1)
            }
            .lineLimit(1).minimumScaleFactor(0.7)
            if parcel.steps > 0 { Track(value: Double(parcel.step) / Double(parcel.steps), color: color, symbol: "shippingbox.fill", steps: parcel.steps) }
        }
        .accessibilityElement(children: .combine).accessibilityValue(parcel.steps > 0 ? "Step \(parcel.step) of \(parcel.steps)" : "")
        .scene(.plain) { Glow(color.opacity(0.3), at: .bottomLeading, size: 260) }
    }
}

// MARK: Food and health

private struct IngredientsPiece: View {
    let ingredients: [Drawing.Row]

    var body: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 14, verticalSpacing: 7) {
            ForEach(Array(ingredients.enumerated()), id: \.offset) { _, item in
                GridRow {
                    Text(item.end).foregroundStyle(Color(hue: 0.085, saturation: 0.55, brightness: 1)).monospacedDigit().fixedSize()
                    Text(item.title).frame(maxWidth: .infinity, alignment: .leading)
                }
                .lineLimit(1)
            }
        }
        .font(.system(size: 15, weight: .semibold)).scene()
    }
}

/// Parts of a whole, as beads of one arch.
struct ArchShare: View {
    struct Part { var label: String, text: String, value: Double, color: Color }
    let parts: [Part]
    var middle = "", unit = ""

    var body: some View {
        let all = max(parts.reduce(0) { $0 + max(0, $1.value) }, 0.001)
        VStack(spacing: 10) {
            VStack(spacing: -3) {
                Text(middle).font(Say.big(38)).monospacedDigit()
                Text(unit).font(Say.small).foregroundStyle(.white.opacity(0.65))
            }
            .frame(height: 96, alignment: .bottom).padding(.horizontal, 70)
            let rows = parts.count > 4 ? stride(from: 0, to: parts.count, by: 3).map { Array(parts[$0..<min($0 + 3, parts.count)]) } : [parts]
            VStack(spacing: 8) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    HStack(alignment: .top, spacing: 8) {
                        ForEach(Array(row.enumerated()), id: \.offset) { _, part in
                            VStack(spacing: 0) { Text(part.text).font(Say.main).monospacedDigit(); Text(part.label).font(Say.small).foregroundStyle(part.color) }.frame(maxWidth: .infinity)
                        }
                    }
                }
            }
        }
        .lineLimit(1).minimumScaleFactor(0.5).accessibilityElement(children: .combine)
        .scene(.plain) {
            GeometryReader { place in
                let arch = Arch(top: 29, rise: 86, beyond: -50), end = 14.5 / arch.length(place.size.width)
                Glow(parts.first?.color.opacity(0.28) ?? .clear, at: .top, size: 170)
                // Even the smallest has room for a whole bead, which the others give up.
                let least = end * 2 + 0.001, small = parts.filter { max(0, $0.value) / all < least }, rest = max(0.001, all - small.reduce(0) { $0 + max(0, $1.value) })
                let shares = parts.map { max(0, $0.value) / all < least ? least : max(0, $0.value) / rest * (1 - least * CGFloat(small.count)) }
                ForEach(Array(parts.enumerated()), id: \.offset) { index, part in
                    let from = shares.prefix(index).reduce(0, +) + end, to = from + shares[index] - end * 2
                    arch.part(from, max(from + 0.0001, to)).stroke(part.color, style: StrokeStyle(lineWidth: 25, lineCap: .round))
                    // Glass is lighter along its upper edge.
                    Arch(top: 22, rise: 90, beyond: -43, from: from, to: max(from + 0.0001, to)).stroke(.white.opacity(0.3), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                }
            }
        }
    }
}

private struct NutritionPiece: View {
    let energy: String, parts: [Drawing.Point]

    var body: some View {
        let number = energy.prefix { $0.isNumber || $0 == "," || $0 == "." }, unit = energy.dropFirst(number.count).trimmingCharacters(in: .whitespaces)
        let colors = [Color(hue: 0.96, saturation: 0.55, brightness: 1), Color(hue: 0.12, saturation: 0.62, brightness: 1), Color(hue: 0.5, saturation: 0.5, brightness: 0.95)]
        ArchShare(parts: parts.enumerated().map { .init(label: $1.label, text: $1.text, value: $1.value, color: colors[$0 % 3]) }, middle: number.isEmpty ? energy : String(number), unit: number.isEmpty ? "" : unit)
    }
}

/// From the moon to the sun.
private struct SleepPiece: View {
    let from: Int, to: Int

    var body: some View {
        let asleep = (to - from + 1440) % 1440
        // From six to noon for a night, or the hours around a nap.
        let start = from >= 1080 || from < 480 ? 1080 : max(0, from - 120), room = Double(start == 1080 ? 1080 : max(asleep + 240, 480)), at = min(0.9, Double((from - start + 1440) % 1440) / room), end = min(1, at + Double(asleep) / room)
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            VStack(spacing: -1) {
                said(length(asleep), Hue.night.tint).font(.system(size: 26, weight: .semibold))
                Text("asleep").font(Say.small).foregroundStyle(Hue.night.tint)
            }
            .padding(.bottom, 2)
            HStack { Text(clock(from)); Spacer(); Text(clock(to)) }.font(Say.main)
        }
        .monospacedDigit().lineLimit(1).frame(height: 132).accessibilityElement(children: .combine)
        .scene(.night) {
            GeometryReader { place in
                let arch = Arch(top: 34, rise: 78, beyond: 6), first = 0.08 + 0.84 * at, last = 0.08 + 0.84 * end, warm = Color(hue: 0.1, saturation: 0.6, brightness: 1)
                let moon = arch.point(first, width: place.size.width), sun = arch.point(last, width: place.size.width)
                Weathering(kind: .stars)
                Glow(warm.opacity(0.4), at: .init(x: sun.x / place.size.width, y: sun.y / place.size.height), size: 130)
                arch.stroke(LinearGradient(colors: [.white.opacity(0), .white.opacity(0.1), .white.opacity(0.1), .white.opacity(0)], startPoint: .leading, endPoint: .trailing), style: StrokeStyle(lineWidth: 30))
                arch.part(first, last).stroke(LinearGradient(colors: [Color(hue: 0.7, saturation: 0.62, brightness: 0.95), Color(hue: 0.82, saturation: 0.42, brightness: 0.95), asleep < 90 ? Color(hue: 0.82, saturation: 0.42, brightness: 0.95) : warm], startPoint: .init(x: moon.x / place.size.width, y: 0.5), endPoint: .init(x: sun.x / place.size.width, y: 0.5)), style: StrokeStyle(lineWidth: 30, lineCap: .round))
                Bead(symbol: "moon.fill", color: Color(hue: 0.7, saturation: 0.65, brightness: 0.7), width: 34, height: 34).position(moon)
                if hypot(sun.x - moon.x, sun.y - moon.y) > 40 { Bead(symbol: "sun.max.fill", color: warm.mix(.black, 0.2), width: 34, height: 34).position(sun) }
            }
        }
    }
}

/// Days in a row hold together, and a missed one breaks them apart.
private struct StreakPiece: View {
    let count: String, label: String, days: [Bool]

    var body: some View {
        let names = Calendar.current.veryShortWeekdaySymbols, today = Calendar.current.component(.weekday, from: Date()) - 1, hue = Hue.ember
        VStack(spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "flame.fill").font(.system(size: 22)).foregroundStyle(LinearGradient(colors: [.yellow, .orange], startPoint: .top, endPoint: .bottom)).accessibilityHidden(true)
                said(count, hue.tint).font(.system(size: 28, weight: .semibold)).monospacedDigit()
                Spacer(minLength: 0)
                Text(label).font(Say.main).foregroundStyle(hue.tint)
            }
            .lineLimit(1).minimumScaleFactor(0.6)
            let links = zip(days, days.dropFirst()).map { $0 && $1 }
            LobeRow(items: days, now: days.count - 1, links: links, fill: .clear, height: 58) { index, isDone in
                VStack(spacing: 5) {
                    // The last one is today.
                    Text(names[(today - (days.count - 1 - index) + 14) % 7]).font(Say.small.weight(.semibold))
                    Image(systemName: isDone ? "checkmark" : "minus").font(.system(size: 12, weight: .heavy)).frame(height: 12)
                }
                .foregroundStyle(isDone ? AnyShapeStyle(hue.top) : AnyShapeStyle(hue.tint.opacity(0.7)))
            }
            .background { StreakShape(days: days, links: links).fill(.white.opacity(0.94)); StreakShape(days: days.map(!), links: nil).fill(.black.opacity(0.2)) }
            .accessibilityElement().accessibilityLabel("\(days.filter(\.self).count) of the last \(days.count) days")
        }
        .scene(hue) { Glow(.orange.opacity(0.65), at: .topLeading, size: 230) }
    }

    /// Only the capsules of these days.
    private struct StreakShape: Shape {
        let days: [Bool], links: [Bool]?
        func path(in area: CGRect) -> Path {
            let width = Lobes.width(days.count, 5, in: area.width), whole = Lobes(count: days.count, links: links ?? days.map { _ in false }).path(in: area)
            var mask = Path()
            for (index, isIn) in days.enumerated() where isIn { mask.addRect(CGRect(x: area.minX + (width + 5) * CGFloat(index) - 2.5, y: area.minY, width: width + 5, height: area.height)) }
            return whole.intersection(mask)
        }
    }
}

// MARK: Numbers and money

/// The same amount twice, so the two melt together.
private struct ConvertPiece: View {
    let amounts: [String]

    /// "8.05 km" is a number and its unit.
    private func parts(_ amount: String) -> (String, String) {
        guard let end = amount.lastIndex(where: \.isNumber) else { return (amount, "") }
        let first = amount.firstIndex(where: \.isNumber) ?? amount.startIndex, before = amount[..<first].trimmingCharacters(in: .whitespaces)
        let after = amount[amount.index(after: end)...].trimmingCharacters(in: .whitespaces)
        // A sign stays with its number, and the name of a unit or a size goes below.
        return before.count > 1 ? (String(amount[first...]), before) : (before + amount[first...end], after)
    }

    var body: some View {
        LobeRow(items: amounts, gap: 6, fill: .white.opacity(0.13), height: 82) { _, amount in
            let (number, unit) = parts(amount)
            VStack(spacing: -1) {
                Text(number).font(.system(size: amounts.count > 2 ? 24 : 30, weight: .semibold)).monospacedDigit()
                if !unit.isEmpty { Text(unit).font(Say.main).foregroundStyle(Hue.day.tint) }
            }
            .lineLimit(1).minimumScaleFactor(0.4).textSelection(.enabled).padding(.horizontal, 14)
        }
        .overlay { HStack(spacing: 0) { ForEach(0..<amounts.count, id: \.self) { index in Color.clear; if index < amounts.count - 1 { Text("=").font(Say.main).foregroundStyle(Hue.day.tint).fixedSize().frame(width: 0) } } }.accessibilityHidden(true) }
        .scene(.plain, inset: 8) { Glow(.blue.opacity(0.45), at: .center, size: 190) }
    }
}

private struct BillPiece: View {
    let bill: Everyday.Bill

    private func line(_ name: String, _ amount: Double, _ side: HorizontalAlignment) -> some View {
        VStack(alignment: side, spacing: 0) {
            Text(name).font(Say.small).foregroundStyle(Hue.leaf.tint)
            Text(Everyday.write(amount, bill.sign)).font(Say.main)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: -2) {
                    Text(Everyday.write(bill.each, bill.sign)).font(Say.big(42))
                    Text(bill.people > 1 ? "each" : "in total").font(Say.main).foregroundStyle(Hue.leaf.tint)
                }
                Spacer(minLength: 0)
                if bill.people > 1 {
                    // Everyone who pays. More than five are a number.
                    HStack(spacing: -9) {
                        ForEach(0..<(bill.people > 5 ? 4 : bill.people), id: \.self) { _ in Bead(symbol: "person.fill", color: Color(hue: 0.41, saturation: 0.7, brightness: 0.6), width: 34, height: 34) }
                        if bill.people > 5 { Bead(color: Color(hue: 0.41, saturation: 0.7, brightness: 0.6), width: 34, height: 34).overlay { Text("+\(bill.people - 4)").font(.system(size: 12, weight: .bold)) } }
                    }
                    .accessibilityElement().accessibilityLabel("\(bill.people) people")
                }
            }
            if bill.tip > 0 || bill.people > 1 {
                HStack(alignment: .top, spacing: 10) {
                    line(bill.title.isEmpty ? "Bill" : bill.title, bill.amount, .leading)
                    if bill.tip > 0 {
                        Spacer(minLength: 0)
                        line("Tip \((bill.tip).formatted(.percent.precision(.fractionLength(0...1))))", bill.amount * bill.tip, bill.people > 1 ? .center : .trailing)
                        if bill.people > 1 { Spacer(minLength: 0); line("Total", bill.total, .trailing) }
                    }
                }
            }
        }
        .monospacedDigit().lineLimit(1).minimumScaleFactor(0.4)
        .scene(.leaf) { Glow(Color(hue: 0.4, saturation: 0.7, brightness: 0.8).opacity(0.5), at: .topTrailing, size: 230) }
    }
}

/// Its course fills the card, and the bead is now.
private struct PricePiece: View {
    let price: Everyday.Price

    var body: some View {
        let isDown = price.change.hasPrefix("-") || price.change.hasPrefix("−"), color: Color = price.change.isEmpty ? .blue : isDown ? Color(hue: 0.99, saturation: 0.7, brightness: 1) : Color(hue: 0.38, saturation: 0.72, brightness: 0.88)
        let hasCourse = price.course.count > 1
        VStack(alignment: .leading, spacing: -1) {
            HStack(alignment: .firstTextBaseline) {
                Text(price.name).foregroundStyle(.white.opacity(0.65))
                Spacer(minLength: 8)
                Text(price.change).foregroundStyle(color.mix(.white, 0.25)).fixedSize()
            }
            .font(Say.main)
            Text(price.value).font(Say.big(34)).minimumScaleFactor(0.5)
            if hasCourse { Spacer(minLength: 0) }
        }
        .monospacedDigit().lineLimit(1).frame(maxWidth: .infinity, alignment: .leading).frame(height: hasCourse ? 122 : nil).accessibilityElement(children: .combine)
        .scene(.plain) { if hasCourse { CourseArt(values: price.course, color: color, top: 82) } else { Glow(color.opacity(0.4), at: .bottomTrailing, size: 220) } }
    }
}

/// A line over the whole card with light below it.
struct CourseArt: View {
    let values: [Double], color: Color
    let top: CGFloat
    var bottom: CGFloat = 20

    var body: some View {
        GeometryReader { place in
            let area = CGRect(x: 0, y: top, width: place.size.width - 28, height: place.size.height - top - bottom), last = Course.points(values, in: area).last ?? .zero
            Group {
                Course(values: values, isClosed: true).fill(LinearGradient(colors: [color.opacity(0.5), color.opacity(0)], startPoint: .init(x: 0.5, y: 0), endPoint: .init(x: 0.5, y: 1 + bottom / area.height)))
                    .mask { LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.86), .init(color: .clear, location: 1)], startPoint: .leading, endPoint: .trailing).padding(.trailing, -28).padding(.vertical, -400) }
                Course(values: values).stroke(LinearGradient(colors: [color.opacity(0.15), color.mix(.white, 0.2)], startPoint: .leading, endPoint: .trailing), style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
            }
            .frame(width: area.width, height: area.height).offset(y: area.minY)
            Glow(color.opacity(0.5), at: .init(x: last.x / place.size.width, y: last.y / place.size.height), size: 70)
            Bead(color: color, width: 20, height: 20).position(last)
        }
    }
}

// MARK: Words

private struct MeaningPiece: View {
    let meaning: Everyday.Meaning
    @MainActor private static var voice: AVSpeechSynthesizer?

    private func say() {
        let voice = Self.voice ?? AVSpeechSynthesizer()
        Self.voice = voice
        voice.stopSpeaking(at: .immediate)
        voice.speak(AVSpeechUtterance(string: meaning.word))
    }

    var body: some View {
        let tint = Hue.violet.tint
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                // Beside the word it says.
                HStack(spacing: 10) {
                    Text(meaning.word).font(.system(size: 28, weight: .semibold)).minimumScaleFactor(0.5)
                    Button(action: say) { Bead(symbol: "speaker.wave.2.fill", color: Color(hue: 0.74, saturation: 0.6, brightness: 0.75), width: 30, height: 30).contentShape(Circle()) }
                        .buttonStyle(PressedButton()).help("Say it").accessibilityLabel("Say it")
                }
                Facts([meaning.kind, meaning.sound], tint: tint)
            }
            .lineLimit(1)
            Text(meaning.meaning).font(.system(size: 15, weight: .medium)).lineSpacing(2).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading).scene(.violet) { Glow(Color(hue: 0.8, saturation: 0.6, brightness: 0.9).opacity(0.45), at: .topTrailing, size: 240) }
    }
}

/// Something to take along. The button comes after it, where reading ends.
private struct Takeaway: View {
    let title: String, text: String, detail: String, hue: Hue
    var font = Font.system(size: 15, weight: .medium)

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(Say.small).foregroundStyle(hue.tint).lineLimit(1)
                Text(text).font(font).lineSpacing(2).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                if !detail.isEmpty { Text(detail).font(Say.small).foregroundStyle(hue.tint).lineLimit(2) }
            }
            WideButton("Copy", done: "Copied") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading).scene(hue) { Glow(.white.opacity(0.14), at: .topLeading, size: 260) }
    }
}

private struct TranslationPiece: View {
    let translation: Everyday.Translation
    var body: some View { Takeaway(title: translation.language.isEmpty ? translation.from : "\(translation.from) in \(translation.language)", text: translation.to, detail: translation.sound, hue: .sea, font: .system(size: translation.to.count < 60 ? 24 : 17, weight: .semibold)) }
}

private struct CardPiece: View {
    let question: String, answer: String
    @State private var isShown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button { isShown.toggle() } label: {
            VStack(spacing: 8) {
                Text(question).font(Say.main).foregroundStyle(Hue.violet.tint)
                Text(answer).font(.system(size: 26, weight: .semibold)).blur(radius: isShown ? 0 : 10).opacity(isShown ? 1 : 0.85)
            }
            .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity)
            .scene(.violet) { Glow(Color(hue: 0.78, saturation: 0.5, brightness: 1).opacity(isShown ? 0.55 : 0.3), size: 210) }.contentShape(Rectangle())
        }
        .buttonStyle(PressedButton()).animation(reduceMotion ? nil : .smooth(duration: 0.35), value: isShown)
        .help(isShown ? "Hide the answer" : "Show the answer")
        .accessibilityElement(children: .ignore).accessibilityAddTraits(.isButton).accessibilityAction { isShown.toggle() }
        .accessibilityLabel(question).accessibilityValue(isShown ? answer : "Hidden answer")
    }
}

// MARK: Going out

private struct WorkPiece: View {
    let work: Everyday.Work

    var body: some View {
        let isSound = work.symbol == "music.note" || work.symbol == "mic.fill", color = isSound ? Color(hue: 0.95, saturation: 0.7, brightness: 0.9) : Color(hue: 0.65, saturation: 0.65, brightness: 0.9)
        HStack(spacing: 14) {
            Bead(symbol: work.symbol, color: color, width: 56, height: 56.01)
            VStack(alignment: .leading, spacing: 2) {
                Text(work.title).font(.system(size: 20, weight: .semibold)).lineLimit(2).minimumScaleFactor(0.8)
                Facts(work.facts)
            }
            Spacer(minLength: 8)
            if let stars = work.stars { StarCount(value: stars) }
        }
        // As if it were shown right here.
        .scene(.plain) { Glow(color.opacity(0.6), at: .init(x: 0.13, y: 0.5), size: 240) }
    }
}

/// Each side has its light, and the time runs along the bottom.
private struct MatchPiece: View {
    let match: Everyday.Match

    var body: some View {
        // Minutes mean it's being played.
        let isLive = match.status.contains("'") || match.status.contains("’") || match.status.lowercased().contains("live"), minute = isLive ? Double(match.status.prefix { $0.isNumber }) : nil
        let green = Color(hue: 0.38, saturation: 0.55, brightness: 1)
        VStack(spacing: 2) {
            if !match.league.isEmpty { Text(match.league).font(Say.small).foregroundStyle(.white.opacity(0.65)) }
            HStack(spacing: 14) {
                side(match.home, isBehind: match.home.value < match.away.value).multilineTextAlignment(.trailing).frame(maxWidth: .infinity, alignment: .trailing)
                HStack(spacing: 10) {
                    Text(match.home.text).opacity(match.home.value < match.away.value ? 0.55 : 1)
                    Text("–").foregroundStyle(.white.opacity(0.5))
                    Text(match.away.text).opacity(match.away.value < match.home.value ? 0.55 : 1)
                }
                .font(Say.big(42)).monospacedDigit().fixedSize()
                side(match.away, isBehind: match.away.value < match.home.value).frame(maxWidth: .infinity, alignment: .leading)
            }
            if !match.status.isEmpty { Text(match.status).font(Say.small.weight(.semibold)).foregroundStyle(isLive ? green : .white.opacity(0.65)).monospacedDigit() }
            if let minute {
                Capsule().fill(.white.opacity(0.16)).frame(height: 4).overlay {
                    GeometryReader { place in
                        let x = max(4, place.size.width * min(1, minute / 90))
                        Capsule().fill(LinearGradient(colors: [green.opacity(0.2), green], startPoint: .leading, endPoint: .trailing)).frame(width: x)
                        Circle().fill(.white).frame(width: 10, height: 10).position(x: x, y: 2)
                    }
                }
                .padding(.top, 9).padding(.bottom, 3).accessibilityHidden(true)
            }
        }
        .lineLimit(1).accessibilityElement(children: .combine)
        .scene(.plain) {
            let blue = Color(hue: 0.6, saturation: 0.8, brightness: 0.95), red = Color(hue: 0.97, saturation: 0.7, brightness: 0.95)
            // Reds aren't blue.
            let isRedHome = match.home.label.lowercased().hasPrefix("red") || match.away.label.lowercased().hasPrefix("blue")
            Glow((isRedHome ? red : blue).opacity(0.48), at: .leading, size: 190)
            Glow((isRedHome ? blue : red).opacity(0.48), at: .trailing, size: 190)
        }
    }

    private func side(_ team: Drawing.Point, isBehind: Bool) -> some View { Text(team.label).font(team.label.split(separator: " ").contains { $0.count > 9 } ? .system(size: 13, weight: .semibold) : Say.main).foregroundStyle(.white.opacity(isBehind ? 0.65 : 1)).lineLimit(2).minimumScaleFactor(0.7) }
}

// MARK: Time

/// Every place is under its own sky.
private struct ClocksPiece: View {
    let clocks: [Everyday.Clock]

    var body: some View {
        TimelineView(.everyMinute) { context in
            if let only = clocks.first, clocks.count == 1 {
                let zone = TimeZone(identifier: only.zone) ?? .current, hue = Self.sky(zone, context.date)
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: -1) {
                        Text(only.name).font(Say.main)
                        Text(Self.time(context.date, zone)).font(Say.big(44)).monospacedDigit()
                        Text(Self.away(zone, at: context.date)).font(Say.main).foregroundStyle(hue.tint)
                    }
                    .lineLimit(1).minimumScaleFactor(0.6)
                    Spacer(minLength: 0)
                    Face(date: context.date, zone: zone).scaleEffect(1.5).frame(width: 81, height: 81)
                }
                .scene(hue) { if hue == .night { Weathering(kind: .stars) }; Glow(.white.opacity(0.2), at: .init(x: 0.85, y: 0.5), size: 150) }
            } else {
                HStack(spacing: 5) {
                    ForEach(Array(clocks.enumerated()), id: \.offset) { _, clock in
                        let zone = TimeZone(identifier: clock.zone) ?? .current, hue = Self.sky(zone, context.date)
                        VStack(spacing: 8) {
                            Face(date: context.date, zone: zone)
                            VStack(spacing: 0) {
                                Text(Self.time(context.date, zone)).font(Say.main).monospacedDigit()
                                Text(clock.name).font(Say.small.weight(.semibold))
                                Text(Self.away(zone, at: context.date)).font(.system(size: 11, weight: .medium)).foregroundStyle(hue.tint)
                            }
                            .lineLimit(1).minimumScaleFactor(0.6)
                        }
                        .padding(.horizontal, 8).frame(maxWidth: .infinity).frame(height: 140)
                    }
                }
                .background {
                    HStack(spacing: 0) { ForEach(Array(clocks.enumerated()), id: \.offset) { _, clock in let hue = Self.sky(TimeZone(identifier: clock.zone) ?? .current, context.date); LinearGradient(colors: [hue.top, hue.bottom], startPoint: .top, endPoint: .bottom) } }
                        .clipShape(Lobes(count: clocks.count, corner: 28))
                }
                .scene(inset: 8)
            }
        }
    }

    private static func sky(_ zone: TimeZone, _ date: Date) -> Hue {
        let time = Calendar.current.dateComponents(in: zone, from: date)
        return .sky(at: (time.hour ?? 12) * 60 + (time.minute ?? 0))
    }

    private static func time(_ date: Date, _ zone: TimeZone) -> String {
        var style = Date.FormatStyle(date: .omitted, time: .shortened)
        style.timeZone = zone
        return date.formatted(style)
    }

    /// How far it is from here, and whether it's another day there.
    private static func away(_ zone: TimeZone, at date: Date) -> String {
        let minutes = (zone.secondsFromGMT(for: date) - TimeZone.current.secondsFromGMT(for: date)) / 60
        guard minutes != 0 else { return "Same as here" }
        let far = abs(minutes)
        return (far % 60 == 0 ? "\(far / 60) h" : "\(far / 60):\(far % 60 < 10 ? "0" : "")\(far % 60) h") + (minutes > 0 ? " ahead" : " behind")
    }

    /// White by day and dark by night.
    private struct Face: View {
        let date: Date, zone: TimeZone

        var body: some View {
            var calendar = Calendar.current
            calendar.timeZone = zone
            let time = calendar.dateComponents([.hour, .minute], from: date), hour = time.hour ?? 0, minute = Double(time.minute ?? 0), isDay = (6..<18).contains(hour)
            return Circle().fill(.white.opacity(isDay ? 0.94 : 0.14)).frame(width: 54, height: 54)
                .overlay { ForEach(0..<12, id: \.self) { mark in Capsule().fill((isDay ? Color.black : .white).opacity(mark % 3 == 0 ? 0.6 : 0.22)).frame(width: 1.5, height: 4).offset(y: -22.5).rotationEffect(.degrees(Double(mark) * 30)) } }
                .overlay { hand(14, 3, (Double(hour % 12) + minute / 60) * 30, isDay) }
                .overlay { hand(20, 2, minute * 6, isDay) }
                .overlay { Circle().fill(.orange).frame(width: 5, height: 5) }
                .accessibilityHidden(true)
        }

        private func hand(_ length: CGFloat, _ width: CGFloat, _ angle: Double, _ isDay: Bool) -> some View {
            Capsule().fill(isDay ? .black : .white).frame(width: width, height: length).offset(y: -length / 2).rotationEffect(.degrees(angle))
        }
    }
}

private struct DatePiece: View {
    let date: Date, label: String

    var body: some View {
        let days = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: Date()), to: Calendar.current.startOfDay(for: date)).day ?? 0, red = Color(hue: 0.98, saturation: 0.75, brightness: 0.95)
        HStack(spacing: 14) {
            VStack(spacing: -1) {
                Text(date.formatted(.dateTime.month(.abbreviated)).uppercased()).font(.system(size: 11, weight: .bold)).foregroundStyle(.red)
                Text(date.formatted(.dateTime.day())).font(.system(size: 29, weight: .semibold)).foregroundStyle(.black).monospacedDigit()
            }
            .frame(width: 56, height: 56).background(.white.opacity(0.95), in: RoundedRectangle(cornerRadius: 14, style: .continuous)).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(label.isEmpty ? date.formatted(.dateTime.day().month(.wide)) : label).font(Say.main).lineLimit(2).minimumScaleFactor(0.8)
                Text(date.formatted(.dateTime.weekday(.wide))).font(Say.small).foregroundStyle(.white.opacity(0.65))
            }
            Spacer(minLength: 6)
            if abs(days) < 2 { Text(days == 0 ? "Today" : days == 1 ? "Tomorrow" : "Yesterday").font(Say.main).fixedSize() } else {
                VStack(alignment: .trailing, spacing: -2) {
                    Text("\(abs(days))").font(.system(size: 30, weight: .semibold)).monospacedDigit()
                    Text(days > 0 ? "days to go" : "days ago").font(Say.small).foregroundStyle(.white.opacity(0.65))
                }
                .fixedSize().accessibilityElement(children: .combine)
            }
        }
        .scene(.plain) { Glow(red.opacity(0.55), at: .init(x: 0.13, y: 0.5), size: 230) }
    }
}

private struct MonthPiece: View {
    let month: Everyday.Month

    private func week(@ViewBuilder _ day: @escaping (Int) -> some View) -> some View {
        HStack(spacing: 0) {
            ForEach(0..<7, id: \.self) { place in
                if place > 0 { Spacer(minLength: 0) }
                day(place)
            }
        }
    }

    /// Marked days beside each other are one capsule.
    private func runs(_ isMarked: (Int) -> Bool) -> [ClosedRange<Int>] {
        (0..<7).reduce(into: []) { runs, place in
            guard isMarked(place) else { return }
            if let last = runs.last, last.upperBound == place - 1 { runs[runs.count - 1] = last.lowerBound...place } else { runs.append(place...place) }
        }
    }

    var body: some View {
        let calendar = Calendar.current, first = calendar.date(from: DateComponents(year: month.year, month: month.month, day: 1)) ?? Date()
        let count = calendar.range(of: .day, in: .month, for: first)?.count ?? 30, empty = (calendar.component(.weekday, from: first) - calendar.firstWeekday + 7) % 7
        let names = calendar.veryShortWeekdaySymbols, today = calendar.isDate(first, equalTo: Date(), toGranularity: .month) ? calendar.component(.day, from: Date()) : 0
        VStack(spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(first.formatted(.dateTime.month(.wide).year())).font(.headline)
                Spacer()
                if !month.label.isEmpty { HStack(spacing: 6) { Circle().fill(.white).frame(width: 7, height: 7); Text(month.label).font(.callout).foregroundStyle(.secondary) } }
            }
            .lineLimit(1)
            VStack(spacing: 2) {
                week { Text(names[($0 + calendar.firstWeekday - 1) % 7]).font(.caption).foregroundStyle(.secondary).frame(width: 26) }
                ForEach(0..<((empty + count + 6) / 7), id: \.self) { row in
                    week { place in
                        let day = row * 7 + place - empty + 1, isMarked = month.marked.contains(day) && day <= count
                        Text((1...count).contains(day) ? "\(day)" : " ").font(.callout.weight(isMarked || day == today ? .semibold : .regular)).monospacedDigit()
                            .foregroundStyle(isMarked ? .black : day == today ? .red : .white.opacity(0.8))
                            .frame(width: 26, height: 26)
                    }
                    .background {
                        GeometryReader { space in
                            let step = (space.size.width - 26) / 6
                            ForEach(runs { let day = row * 7 + $0 - empty + 1; return day <= count && month.marked.contains(day) }, id: \.lowerBound) { run in
                                Capsule().fill(Color(white: 0.94)).frame(width: 26 + step * CGFloat(run.count - 1)).offset(x: step * CGFloat(run.lowerBound))
                            }
                        }
                    }
                }
            }
            // The numbers are in line with the edges of everything else, not their circles.
            .padding(.horizontal, -6).padding(.bottom, -6)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(first.formatted(.dateTime.month(.wide).year())), \(month.label) \(month.marked.map(String.init).joined(separator: ", "))")
    }
}

// MARK: Deciding and listing

private struct WeighPiece: View {
    let pros: [String], cons: [String]
    private let good = Color(hue: 0.38, saturation: 0.55, brightness: 1), bad = Color(hue: 0.08, saturation: 0.65, brightness: 1)

    private func column(_ title: String, _ items: [String], _ symbol: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(Say.main).foregroundStyle(color)
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Image(systemName: symbol).font(.system(size: 10, weight: .heavy)).foregroundStyle(color).frame(width: 11, alignment: .leading).accessibilityHidden(true)
                    Text(item).font(.system(size: 14, weight: .medium)).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            if !pros.isEmpty { column("For", pros, "plus", good) }
            if !cons.isEmpty { column("Against", cons, "minus", bad) }
        }
        .scene(.plain) { if !pros.isEmpty { Glow(good.opacity(0.26), at: .topLeading, size: 230) }; if !cons.isEmpty { Glow(bad.opacity(0.28), at: pros.isEmpty ? .topLeading : .topTrailing, size: 230) } }
    }
}

/// Two beside each other, so a shopping list fits.
private struct GroupsPiece: View {
    let groups: [Everyday.Group]

    var body: some View {
        let rows = stride(from: 0, to: groups.count, by: 2).map { Array(groups[$0..<min($0 + 2, groups.count)]) }
        VStack(spacing: 14) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(alignment: .top, spacing: 16) {
                    ForEach(Array(row.enumerated()), id: \.offset) { _, group in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(group.name).font(Say.small).foregroundStyle(.white.opacity(0.65))
                            ForEach(Array(group.items.enumerated()), id: \.offset) { Text($0.element).font(.system(size: 15, weight: .semibold)) }
                        }
                        .lineLimit(1).frame(maxWidth: .infinity, alignment: .topLeading)
                    }
                }
            }
        }
    }
}
