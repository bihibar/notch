import AVFoundation
import Charts
import NotchCore
import SwiftUI

/// Draws the everyday pieces. Like the others they're straight on the glass, in the panel's two columns. White says it, grey explains it,
/// and there's a color only where the color means something. Only what can be clicked or taken along has a box.
struct EverydayView: View {
    let piece: Everyday

    var body: some View {
        switch piece {
        case .weather(let weather): WeatherPiece(weather: weather)
        case .hours(let hours): HoursPiece(hours: hours)
        case .forecast(let days): ForecastPiece(days: days)
        case .sun(let rise, let set, let zone): SunPiece(rise: rise, set: set, zone: TimeZone(identifier: zone) ?? .current)
        case .scale(let spot, let value, let label, let word): ScalePiece(spot: spot, value: value, label: label, word: word)
        case .flight(let flight): FlightPiece(flight: flight)
        case .trip(let trip): TripPiece(trip: trip)
        case .places(let places): PlacesPiece(places: places)
        case .parcel(let parcel): ParcelPiece(parcel: parcel)
        case .recipe(let title, let facts):
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.title3.weight(.semibold)).lineLimit(2)
                Facts(facts)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case .ingredients(let all): IngredientsPiece(ingredients: all)
        case .nutrition(let energy, let parts): NutritionPiece(energy: energy, parts: parts)
        case .sleep(let from, let to): SleepPiece(from: from, to: to)
        case .streak(let count, let label, let days): StreakPiece(count: count, label: label, days: days)
        case .math(let question, let result):
            VStack(spacing: 2) {
                Text(question).font(.callout).foregroundStyle(.secondary).lineLimit(2).multilineTextAlignment(.center)
                Text(result).font(.system(size: 34, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.5)
            }
            .monospacedDigit().textSelection(.enabled).frame(maxWidth: .infinity)
        case .convert(let amounts): ConvertPiece(amounts: amounts)
        case .bill(let bill): BillPiece(bill: bill)
        case .budget(let budgets): BudgetPiece(budgets: budgets)
        case .price(let price): PricePiece(price: price)
        case .meaning(let meaning): MeaningPiece(meaning: meaning)
        case .translation(let translation): TranslationPiece(translation: translation)
        case .message(let to, let text): MessagePiece(to: to, text: text)
        case .card(let question, let answer): CardPiece(question: question, answer: answer)
        case .work(let work): WorkPiece(work: work)
        case .match(let match): MatchPiece(match: match)
        case .clocks(let clocks): ClocksPiece(clocks: clocks)
        case .date(let date, let label): DatePiece(date: date, label: label)
        case .month(let month): MonthPiece(month: month)
        case .weigh(let pros, let cons): WeighPiece(pros: pros, cons: cons)
        case .groups(let groups): GroupsPiece(groups: groups)
        }
    }
}

// MARK: Shared

/// Small things to know, one after the other.
private struct Facts: View {
    let facts: [String]
    init(_ facts: [String]) { self.facts = facts.filter { !$0.isEmpty } }

    var body: some View { if !facts.isEmpty { Text(facts.joined(separator: " · ")).font(.callout).foregroundStyle(.secondary).monospacedDigit().lineLimit(1) } }
}

/// A symbol in a circle, as wide as a person's initials.
private struct Badge: View {
    let symbol: String
    var number: Int?
    var body: some View {
        Group { if let number { Text("\(number)").monospacedDigit() } else { Image(systemName: symbol) } }.font(.system(size: 12, weight: number == nil ? .medium : .semibold)).frame(width: 28, height: 28).background(.white.opacity(0.16), in: Circle()).accessibilityHidden(true)
    }
}

private struct StarCount: View {
    let value: Double
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "star.fill").font(.system(size: 10)).foregroundStyle(.yellow).accessibilityHidden(true)
            Text(value, format: .number.precision(.fractionLength(1))).font(.callout.weight(.semibold)).monospacedDigit()
        }
        .accessibilityElement(children: .ignore).accessibilityLabel("\(value.formatted()) of 5 stars")
    }
}

/// Green when it's going well, orange when it isn't, red when it's off.
private func tone(_ status: String) -> Color {
    let words = status.lowercased()
    if ["cancel", "lost", "failed", "closed"].contains(where: words.contains) { return .red }
    if ["delay", "late", "wait", "held"].contains(where: words.contains) { return .orange }
    return ["on time", "early", "landed", "deliver", "boarding", "arrived", "open"].contains(where: words.contains) ? .green : .secondary
}

private func clock(_ minutes: Int) -> String {
    let day = Calendar.current.startOfDay(for: Date()), time = Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: day) ?? day
    return time.formatted(date: .omitted, time: .shortened)
}

private func length(_ minutes: Int) -> String { minutes % 60 == 0 ? "\(minutes / 60) h" : minutes < 60 ? "\(minutes) min" : "\(minutes / 60) h \(minutes % 60) min" }

// MARK: Sky

private struct WeatherPiece: View {
    let weather: Everyday.Weather

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 0) {
                Text(weather.place).font(.body.weight(.medium))
                Text(weather.now).font(.system(size: 46, weight: .medium)).monospacedDigit().padding(.leading, -3)
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 3) {
                if let symbol = weather.symbol { Image(systemName: symbol).symbolRenderingMode(.multicolor).font(.system(size: 26)).frame(height: 32).accessibilityHidden(true) }
                Text(weather.sky).font(.body.weight(.medium))
                HStack(spacing: 8) {
                    if !weather.high.isEmpty { Label(weather.high, systemImage: "arrow.up").accessibilityLabel("High \(weather.high)") }
                    if !weather.low.isEmpty { Label(weather.low, systemImage: "arrow.down").accessibilityLabel("Low \(weather.low)") }
                }
                .labelStyle(Tight()).font(.callout).foregroundStyle(.secondary).monospacedDigit()
            }
        }
        .lineLimit(1).minimumScaleFactor(0.7)
        .accessibilityElement(children: .combine)
    }

    private struct Tight: LabelStyle {
        func makeBody(configuration: Configuration) -> some View { HStack(spacing: 2) { configuration.icon.font(.system(size: 9, weight: .bold)); configuration.title } }
    }
}

private struct HoursPiece: View {
    let hours: [Drawing.Day]

    var body: some View {
        let hasRain = hours.contains { !$0.low.isEmpty && $0.low != "0%" }
        // The first and the last are in line with the edges of everything else.
        HStack(alignment: .top, spacing: 0) {
            ForEach(Array(hours.enumerated()), id: \.offset) { index, hour in
                if index > 0 { Spacer(minLength: 6) }
                VStack(spacing: 6) {
                    Text(hour.name).font(.callout).foregroundStyle(.secondary)
                    if let symbol = hour.symbol { Image(systemName: symbol).symbolRenderingMode(.multicolor).font(.system(size: 17)).frame(height: 22).accessibilityHidden(true) }
                    Text(hour.value).font(.body.weight(.semibold))
                    // Blue is rain, here and in every weather app.
                    if hasRain { Text(hour.low.isEmpty || hour.low == "0%" ? " " : hour.low).font(.caption.weight(.medium)).foregroundStyle(.cyan).accessibilityLabel("\(hour.low) chance of rain") }
                }
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            }
        }
    }
}

private struct ForecastPiece: View {
    let days: [Everyday.Span]

    /// The color of a temperature. More than any weather in Celsius is Fahrenheit.
    private func color(_ value: Double, isFahrenheit: Bool) -> Color {
        let warmth = min(1, max(0, ((isFahrenheit ? (value - 32) / 1.8 : value) + 5) / 40))
        return Color(hue: 0.56 - 0.5 * warmth, saturation: 0.45 + 0.4 * warmth, brightness: 1)
    }

    var body: some View {
        let least = days.map(\.low).min() ?? 0, most = days.map(\.high).max() ?? 1, room = max(most - least, 1), isFahrenheit = most > 55
        Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 9) {
            ForEach(Array(days.enumerated()), id: \.offset) { _, day in
                GridRow {
                    Text(day.name).font(.body.weight(.medium)).frame(minWidth: 40, alignment: .leading)
                    Group { if let symbol = day.symbol { Image(systemName: symbol).symbolRenderingMode(.multicolor).font(.system(size: 15)) } else { Color.clear } }.frame(width: 24, height: 18).accessibilityHidden(true)
                    Text("\(day.low.formatted(.number.precision(.fractionLength(0))))°").foregroundStyle(.secondary).frame(minWidth: 28, alignment: .trailing)
                    Capsule().fill(.white.opacity(0.14)).frame(height: 5).overlay {
                        GeometryReader { place in
                            Capsule().fill(LinearGradient(colors: [color(day.low, isFahrenheit: isFahrenheit), color(day.high, isFahrenheit: isFahrenheit)], startPoint: .leading, endPoint: .trailing))
                                .frame(width: max(5, place.size.width * (day.high - day.low) / room)).offset(x: min(place.size.width - 5, place.size.width * (day.low - least) / room))
                        }
                    }
                    Text("\(day.high.formatted(.number.precision(.fractionLength(0))))°").fontWeight(.medium).frame(minWidth: 28, alignment: .trailing)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .font(.body).monospacedDigit().lineLimit(1)
    }
}

/// The sun's way over the day, and where it is now.
private struct SunPiece: View {
    let rise: Int, set: Int, zone: TimeZone

    private struct Way: Shape {
        /// How much of it to draw, from the left.
        var part: CGFloat = 1
        func path(in area: CGRect) -> Path {
            Path { path in
                for step in 0...Int(60 * part) {
                    let x = CGFloat(step) / 60, point = CGPoint(x: area.minX + area.width * x, y: area.maxY - area.height * sin(.pi * x))
                    if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
                }
            }
        }
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 300)) { context in
            let time = Calendar.current.dateComponents(in: zone, from: context.date), now = (time.hour ?? 0) * 60 + (time.minute ?? 0)
            let part = min(1, max(0, Double(now - rise) / Double(set - rise))), isUp = now > rise && now < set
            VStack(spacing: 6) {
                ZStack(alignment: .bottom) {
                    Way().stroke(.white.opacity(0.2), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    if isUp { Way(part: part).stroke(.yellow.opacity(0.8), style: StrokeStyle(lineWidth: 2, lineCap: .round)) }
                    VStack(spacing: 0) {
                        Text(length(set - rise)).font(.title3.weight(.semibold)).monospacedDigit()
                        Text("of daylight").font(.callout).foregroundStyle(.secondary)
                    }
                    .padding(.bottom, 2)
                    if isUp {
                        GeometryReader { place in Circle().fill(.yellow).frame(width: 12, height: 12).position(x: place.size.width * part, y: place.size.height * (1 - sin(.pi * part))) }
                    }
                }
                .frame(height: 66).padding(.horizontal, 6).padding(.top, 6)
                HStack {
                    Label(clock(rise), systemImage: "sunrise.fill").accessibilityLabel("Sunrise \(clock(rise))")
                    Spacer()
                    Label(clock(set), systemImage: "sunset.fill").accessibilityLabel("Sunset \(clock(set))")
                }
                .symbolRenderingMode(.multicolor).font(.callout.weight(.medium)).monospacedDigit()
            }
        }
    }
}

/// More is better for some things and worse for others, so it's the word that says which.
private struct ScalePiece: View {
    let spot: Double, value: String, label: String, word: String

    var body: some View {
        VStack(spacing: 9) {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text(value).font(.title.weight(.semibold)).monospacedDigit()
                Text(word).font(.body.weight(.medium))
                Spacer(minLength: 8)
                Text(label).font(.callout).foregroundStyle(.secondary)
            }
            .lineLimit(1)
            Capsule().fill(LinearGradient(colors: [.white.opacity(0.12), .white.opacity(0.5)], startPoint: .leading, endPoint: .trailing)).frame(height: 5)
                .overlay { GeometryReader { place in Circle().fill(.white).frame(width: 13, height: 13).position(x: 6.5 + (place.size.width - 13) * spot, y: 2.5) } }
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: Getting there

private struct FlightPiece: View {
    let flight: Everyday.Flight

    private func end(_ place: String, _ time: String, _ side: HorizontalAlignment) -> some View {
        VStack(alignment: side, spacing: 0) {
            Text(place).font(.title.weight(.semibold))
            Text(time.isEmpty ? " " : time).font(.body).foregroundStyle(.secondary).monospacedDigit()
        }
        .lineLimit(1).minimumScaleFactor(0.6)
    }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                end(flight.from, flight.leaves, .leading)
                HStack(spacing: 8) {
                    line
                    Image(systemName: "airplane").font(.system(size: 15)).accessibilityLabel("to")
                    line
                }
                .padding(.bottom, 18)
                end(flight.to, flight.lands, .trailing)
            }
            if !(flight.number + flight.status).isEmpty {
                HStack {
                    Text(flight.number).foregroundStyle(.secondary)
                    Spacer()
                    Text(flight.status).fontWeight(.medium).foregroundStyle(tone(flight.status))
                }
                .font(.callout).lineLimit(1)
            }
        }
    }

    private var line: some View { Capsule().fill(.white.opacity(0.25)).frame(height: 1.5) }
}

private struct TripPiece: View {
    let trip: Everyday.Trip

    var body: some View {
        VStack(spacing: 14) {
            if let map = Whereabouts.map(to: trip.to) { MapPicture(map: map) }
            HStack(spacing: 10) {
                Badge(symbol: trip.symbol)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        Text(trip.time).font(.title3.weight(.semibold))
                        if !trip.detail.isEmpty { Text(trip.detail).font(.callout).foregroundStyle(.secondary) }
                    }
                    .monospacedDigit()
                    HStack(spacing: 5) {
                        Text(trip.from)
                        Image(systemName: "arrow.right").font(.system(size: 9, weight: .bold)).accessibilityLabel("to")
                        Text(trip.to)
                    }
                    .font(.callout).foregroundStyle(.secondary)
                }
                .lineLimit(1)
                Spacer(minLength: 0)
            }
            WideButton("Directions") { Whereabouts.openDirections(to: trip.to, by: trip.symbol) }
        }
    }
}

/// Where they are, and a list of them with the same numbers as on the map.
private struct PlacesPiece: View {
    let places: [Everyday.Place]

    var body: some View {
        VStack(spacing: 14) {
            if let map = Whereabouts.map(of: places.map(\.name)) { MapPicture(map: map) }
            ForEach(Array(places.enumerated()), id: \.offset) { index, place in PlaceLine(place: place, number: places.count > 1 ? index + 1 : nil) }
        }
    }
}

/// The whole line leads to Maps, as the arrow says.
private struct PlaceLine: View {
    let place: Everyday.Place, number: Int?
    @State private var isHovered = false

    var body: some View {
        Button { Whereabouts.open(place.name) } label: {
            HStack(spacing: 10) {
                Badge(symbol: "mappin", number: number)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 8) {
                        Text(place.name).font(.body.weight(.medium)).lineLimit(1)
                        if let stars = place.stars { StarCount(value: stars).fixedSize() }
                    }
                    Facts([place.kind] + place.facts)
                }
                Spacer(minLength: 8)
                Image(systemName: "arrow.up.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(isHovered ? .primary : .secondary).accessibilityHidden(true)
            }
            .padding(.vertical, 7).padding(.horizontal, PanelColumns.inset)
            .background(.white.opacity(isHovered ? 0.08 : 0), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .animation(.easeOut(duration: 0.12), value: isHovered).contentShape(Rectangle())
        }
        .buttonStyle(PressedButton()).onHover { isHovered = $0 }.help("Show in Maps")
        // Lit up from one edge of the panel's fields to the other, without taking more room than its words.
        .padding(.horizontal, -PanelColumns.inset).padding(.vertical, -7)
    }
}

private struct ParcelPiece: View {
    let parcel: Everyday.Parcel

    var body: some View {
        VStack(spacing: 9) {
            HStack(spacing: 10) {
                Badge(symbol: "shippingbox.fill")
                Line(title: parcel.title, detail: parcel.status, end: parcel.arrives)
            }
            if parcel.steps > 0 {
                HStack(spacing: 4) { ForEach(0..<parcel.steps, id: \.self) { Capsule().fill(.white.opacity($0 < parcel.step ? 1 : 0.16)).frame(height: 5) } }
                    .accessibilityElement().accessibilityLabel("Step \(parcel.step) of \(parcel.steps)")
            }
        }
        .font(.body)
    }
}

// MARK: Food and health

private struct IngredientsPiece: View {
    let ingredients: [Drawing.Row]

    var body: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 7) {
            ForEach(Array(ingredients.enumerated()), id: \.offset) { _, item in
                GridRow {
                    Text(item.end).foregroundStyle(.secondary).monospacedDigit().fixedSize()
                    Text(item.title).fontWeight(.medium).frame(maxWidth: .infinity, alignment: .leading)
                }
                .lineLimit(1)
            }
        }
        .font(.body)
    }
}

private struct NutritionPiece: View {
    let energy: String, parts: [Drawing.Point]

    private static func color(_ index: Int) -> Color { [Color(hue: 0.6, saturation: 0.8, brightness: 1), Color(hue: 0.55, saturation: 0.5, brightness: 1), .white.opacity(0.85)][index % 3] }

    var body: some View {
        let number = energy.prefix { $0.isNumber || $0 == "," || $0 == "." }, unit = energy.dropFirst(number.count).trimmingCharacters(in: .whitespaces)
        HStack(spacing: 22) {
            Chart(Array(parts.enumerated()), id: \.offset) { index, part in
                SectorMark(angle: .value("", max(part.value, 0.01)), innerRadius: .ratio(0.8), angularInset: 1.5).cornerRadius(3).foregroundStyle(Self.color(index))
            }
            .chartLegend(.hidden).frame(width: 92, height: 92)
            .overlay {
                VStack(spacing: -1) {
                    Text(number.isEmpty ? energy : String(number)).font(.title3.weight(.semibold)).monospacedDigit()
                    if !number.isEmpty { Text(unit).font(.caption).foregroundStyle(.secondary) }
                }
                .lineLimit(1).minimumScaleFactor(0.6).padding(.horizontal, 12)
            }
            VStack(spacing: 7) {
                ForEach(Array(parts.enumerated()), id: \.offset) { index, part in
                    HStack(spacing: 8) {
                        Circle().fill(Self.color(index)).frame(width: 8, height: 8)
                        Text(part.label)
                        Spacer(minLength: 6)
                        Text(part.text).foregroundStyle(.secondary).monospacedDigit()
                    }
                    .lineLimit(1)
                }
            }
            .font(.body)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct SleepPiece: View {
    let from: Int, to: Int

    var body: some View {
        let asleep = (to - from + 1440) % 1440
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text(length(asleep)).font(.title.weight(.semibold)).monospacedDigit()
                Text("asleep").font(.callout).foregroundStyle(.secondary)
                Spacer(minLength: 8)
                HStack(spacing: 5) {
                    Text(clock(from))
                    Image(systemName: "arrow.right").font(.system(size: 9, weight: .bold)).accessibilityLabel("to")
                    Text(clock(to))
                }
                .font(.callout).foregroundStyle(.secondary).monospacedDigit()
            }
            .lineLimit(1).minimumScaleFactor(0.7)
            // From six to noon for a night, or the hours around a nap.
            let start = from >= 1080 || from < 480 ? 1080 : max(0, from - 120), room = Double(start == 1080 ? 1080 : max(asleep + 240, 480)), at = Double((from - start + 1440) % 1440)
            Capsule().fill(.white.opacity(0.14)).frame(height: 8).overlay {
                GeometryReader { place in
                    Capsule().fill(LinearGradient(colors: [Color(hue: 0.68, saturation: 0.6, brightness: 1), Color(hue: 0.56, saturation: 0.45, brightness: 1)], startPoint: .leading, endPoint: .trailing))
                        .frame(width: max(8, place.size.width * min(1 - at / room, Double(asleep) / room))).offset(x: place.size.width * at / room)
                }
            }
            if start == 1080 {
                HStack(spacing: 0) {
                    ForEach([18, 0, 6, 12], id: \.self) { hour in
                        if hour != 18 { Spacer() }
                        Text(Calendar.current.date(bySettingHour: hour, minute: 0, second: 0, of: Date()) ?? Date(), format: .dateTime.hour())
                    }
                }
                .font(.caption).foregroundStyle(.secondary).monospacedDigit().padding(.top, -3).accessibilityHidden(true)
            }
        }
    }
}

private struct StreakPiece: View {
    let count: String, label: String, days: [Bool]

    var body: some View {
        let names = Calendar.current.veryShortWeekdaySymbols, today = Calendar.current.component(.weekday, from: Date()) - 1
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Image(systemName: "flame.fill").font(.system(size: 18)).foregroundStyle(.orange).accessibilityHidden(true)
                    Text(count).font(.title2.weight(.semibold)).monospacedDigit()
                }
                if !label.isEmpty { Text(label).font(.callout).foregroundStyle(.secondary) }
            }
            .lineLimit(1).minimumScaleFactor(0.7)
            Spacer(minLength: 0)
            HStack(spacing: 7) {
                ForEach(Array(days.enumerated()), id: \.offset) { index, isDone in
                    VStack(spacing: 5) {
                        Circle().fill(.white.opacity(isDone ? 1 : 0.14)).frame(width: 17, height: 17)
                            .overlay { if isDone { Image(systemName: "checkmark").font(.system(size: 8, weight: .heavy)).foregroundStyle(.black) } }
                        // The last one is today.
                        Text(names[(today - (days.count - 1 - index) + 14) % 7]).font(.caption).foregroundStyle(index == days.count - 1 ? .primary : .secondary)
                    }
                }
            }
            .accessibilityElement().accessibilityLabel("\(days.filter(\.self).count) of the last \(days.count) days")
        }
    }
}

// MARK: Numbers and money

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
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            ForEach(Array(amounts.enumerated()), id: \.offset) { index, amount in
                let (number, unit) = parts(amount)
                if index > 0 { Text("=").font(.title2).foregroundStyle(.secondary) }
                VStack(spacing: 1) {
                    Text(number).font(.title.weight(.semibold)).monospacedDigit()
                    if !unit.isEmpty { Text(unit).font(.callout).foregroundStyle(.secondary) }
                }
            }
        }
        .lineLimit(1).minimumScaleFactor(0.5).textSelection(.enabled).frame(maxWidth: .infinity)
    }
}

private struct BillPiece: View {
    let bill: Everyday.Bill

    private func line(_ name: String, _ amount: Double) -> some View {
        HStack { Text(name).foregroundStyle(.secondary); Spacer(minLength: 10); Text(Everyday.write(amount, bill.sign)).fontWeight(.medium).minimumScaleFactor(0.6).layoutPriority(1) }
    }

    var body: some View {
        HStack(alignment: .center, spacing: 20) {
            VStack(alignment: .leading, spacing: 1) {
                Text(Everyday.write(bill.each, bill.sign)).font(.system(size: 30, weight: .semibold)).minimumScaleFactor(0.5)
                Text(bill.people > 1 ? "each, for \(bill.people)" : "in total").font(.callout).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(spacing: 5) {
                line(bill.title.isEmpty ? "Bill" : bill.title, bill.amount)
                if bill.tip > 0 { line("Tip \((bill.tip).formatted(.percent.precision(.fractionLength(0...1))))", bill.amount * bill.tip) }
                if bill.people > 1, bill.tip > 0 { line("Total", bill.total) }
            }
            .font(.callout).frame(width: 156)
        }
        .monospacedDigit().lineLimit(1)
    }
}

private struct BudgetPiece: View {
    let budgets: [Everyday.Budget]

    var body: some View {
        VStack(spacing: 11) {
            ForEach(Array(budgets.enumerated()), id: \.offset) { _, budget in
                let left = budget.limit - budget.spent
                VStack(spacing: 5) {
                    HStack {
                        Text(budget.name).fontWeight(.medium)
                        Spacer(minLength: 8)
                        Text("\(Everyday.write(abs(left), budget.sign)) \(left < 0 ? "over" : "left")").foregroundStyle(left < 0 ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary)).monospacedDigit()
                    }
                    .font(.body).lineLimit(1)
                    Capsule().fill(.white.opacity(0.14)).frame(height: 5).overlay(alignment: .leading) {
                        GeometryReader { Capsule().fill(left < 0 ? .orange : .white).frame(width: max(5, $0.size.width * min(1, budget.spent / budget.limit))) }
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

private struct PricePiece: View {
    let price: Everyday.Price

    var body: some View {
        let isDown = price.change.hasPrefix("-") || price.change.hasPrefix("−"), color: Color = price.change.isEmpty ? .white : isDown ? .red : .green
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 1) {
                Text(price.name).font(.callout).foregroundStyle(.secondary)
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Text(price.value).font(.title.weight(.semibold)).minimumScaleFactor(0.5)
                    if !price.change.isEmpty { Text(price.change).font(.callout.weight(.medium)).foregroundStyle(color).fixedSize() }
                }
                .monospacedDigit()
            }
            .lineLimit(1).layoutPriority(1)
            Spacer(minLength: 0)
            if let least = price.course.min(), let most = price.course.max() {
                let room = max(most - least, 0.0001)
                Chart(Array(price.course.enumerated()), id: \.offset) { index, value in
                    AreaMark(x: .value("", index), yStart: .value("", least - room * 0.2), yEnd: .value("", value)).foregroundStyle(LinearGradient(colors: [color.opacity(0.3), .clear], startPoint: .top, endPoint: .bottom))
                    LineMark(x: .value("", index), y: .value("", value)).foregroundStyle(color).lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                }
                .chartXAxis(.hidden).chartYAxis(.hidden).chartXScale(domain: 0...(price.course.count - 1)).chartYScale(domain: (least - room * 0.2)...(most + room * 0.1))
                .frame(minWidth: 70, maxWidth: 116).frame(height: 42).accessibilityHidden(true)
            }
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
        VStack(alignment: .leading, spacing: 6) {
            VStack(alignment: .leading, spacing: 1) {
                // Beside the word it says.
                HStack(spacing: 8) {
                    Text(meaning.word).font(.title2.weight(.semibold)).minimumScaleFactor(0.7)
                    Button(action: say) { Image(systemName: "speaker.wave.2.fill").font(.system(size: 11, weight: .medium)).frame(width: 24, height: 24).background(.white.opacity(0.14), in: Circle()).contentShape(Circle()) }
                        .buttonStyle(PressedButton()).help("Say it").accessibilityLabel("Say it")
                }
                Facts([meaning.kind, meaning.sound])
            }
            .lineLimit(1)
            Text(meaning.meaning).font(.body).lineSpacing(2).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Something to take along. The button comes after it, where reading ends.
private struct Takeaway: View {
    let title: String, text: String, detail: String
    var font = Font.body

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                Text(text).font(font).lineSpacing(2).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                if !detail.isEmpty { Text(detail).font(.callout).foregroundStyle(.secondary).lineLimit(2) }
            }
            WideButton("Copy", done: "Copied") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct TranslationPiece: View {
    let translation: Everyday.Translation
    var body: some View { Takeaway(title: translation.language.isEmpty ? translation.from : "\(translation.from) in \(translation.language)", text: translation.to, detail: translation.sound, font: .title3.weight(.semibold)) }
}

private struct MessagePiece: View {
    let to: String, text: String
    var body: some View { Takeaway(title: "To \(to)", text: text, detail: "") }
}

private struct CardPiece: View {
    let question: String, answer: String
    @State private var isShown = false
    @State private var isHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button { isShown.toggle() } label: {
            VStack(spacing: 6) {
                Text(question).font(.body).foregroundStyle(.secondary)
                Text(answer).font(.title3.weight(.semibold)).blur(radius: isShown ? 0 : 9).opacity(isShown ? 1 : 0.8)
            }
            .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity).padding(16)
            .background(.white.opacity(isHovered ? 0.17 : 0.1), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .animation(.easeOut(duration: 0.12), value: isHovered).contentShape(Rectangle())
        }
        .buttonStyle(PressedButton()).onHover { isHovered = $0 }
        .animation(reduceMotion ? nil : .smooth(duration: 0.35), value: isShown)
        .help(isShown ? "Hide the answer" : "Show the answer")
        .accessibilityElement(children: .ignore).accessibilityAddTraits(.isButton).accessibilityAction { isShown.toggle() }
        .accessibilityLabel(question).accessibilityValue(isShown ? answer : "Hidden answer")
    }
}

// MARK: Going out

private struct WorkPiece: View {
    let work: Everyday.Work

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: work.symbol).font(.system(size: 16)).foregroundStyle(.white.opacity(0.8)).frame(width: 44, height: 44)
                .background(LinearGradient(colors: [.white.opacity(0.24), .white.opacity(0.1)], startPoint: .top, endPoint: .bottom), in: RoundedRectangle(cornerRadius: 8, style: .continuous)).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(work.title).font(.title3.weight(.semibold)).lineLimit(2)
                Facts(work.facts)
            }
            Spacer(minLength: 8)
            if let stars = work.stars { StarCount(value: stars) }
        }
    }
}

private struct MatchPiece: View {
    let match: Everyday.Match

    var body: some View {
        // Minutes mean it's being played.
        let isLive = match.status.contains("'") || match.status.contains("’") || match.status.lowercased().contains("live")
        VStack(spacing: 3) {
            if !match.league.isEmpty { Text(match.league).font(.callout).foregroundStyle(.secondary) }
            HStack(spacing: 14) {
                side(match.home, isBehind: match.home.value < match.away.value).multilineTextAlignment(.trailing).frame(maxWidth: .infinity, alignment: .trailing)
                HStack(spacing: 9) {
                    Text(match.home.text).opacity(match.home.value < match.away.value ? 0.5 : 1)
                    Text("–").foregroundStyle(.secondary)
                    Text(match.away.text).opacity(match.away.value < match.home.value ? 0.5 : 1)
                }
                .font(.system(size: 34, weight: .semibold)).monospacedDigit().fixedSize()
                side(match.away, isBehind: match.away.value < match.home.value).frame(maxWidth: .infinity, alignment: .leading)
            }
            if !match.status.isEmpty {
                HStack(spacing: 5) {
                    if isLive { Circle().fill(.green).frame(width: 6, height: 6) }
                    Text(match.status).font(.callout.weight(.medium)).foregroundStyle(isLive ? AnyShapeStyle(.green) : AnyShapeStyle(.secondary)).monospacedDigit()
                }
            }
        }
        .lineLimit(1).accessibilityElement(children: .combine)
    }

    private func side(_ team: Drawing.Point, isBehind: Bool) -> some View { Text(team.label).font(.body.weight(.medium)).foregroundStyle(isBehind ? .secondary : .primary).lineLimit(2) }
}

// MARK: Time

private struct ClocksPiece: View {
    let clocks: [Everyday.Clock]

    var body: some View {
        TimelineView(.everyMinute) { context in
            HStack(alignment: .top, spacing: 12) {
                ForEach(Array(clocks.enumerated()), id: \.offset) { _, clock in
                    let zone = TimeZone(identifier: clock.zone) ?? .current
                    let texts = VStack(alignment: clocks.count == 1 ? .leading : .center, spacing: 1) {
                        Text(Self.time(context.date, zone)).font(.title3.weight(.semibold)).monospacedDigit()
                        Text(clock.name).font(.body.weight(.medium))
                        Text(Self.away(zone, at: context.date)).font(.callout).foregroundStyle(.secondary)
                    }
                    .lineLimit(1).minimumScaleFactor(0.7)
                    if clocks.count == 1 { HStack(spacing: 14) { Face(date: context.date, zone: zone); texts; Spacer(minLength: 0) } } else {
                        VStack(spacing: 8) { Face(date: context.date, zone: zone); texts }.frame(maxWidth: .infinity)
                    }
                }
            }
        }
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
        let days = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: Date()), to: Calendar.current.startOfDay(for: date)).day ?? 0
        HStack(spacing: 14) {
            VStack(spacing: -1) {
                Text(date.formatted(.dateTime.month(.abbreviated)).uppercased()).font(.system(size: 10, weight: .bold)).foregroundStyle(.red)
                Text(date.formatted(.dateTime.day())).font(.system(size: 26, weight: .semibold)).foregroundStyle(.black).monospacedDigit()
            }
            .frame(width: 50, height: 50).background(.white.opacity(0.94), in: RoundedRectangle(cornerRadius: 12, style: .continuous)).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(label.isEmpty ? date.formatted(.dateTime.weekday(.wide)) : label).font(.title3.weight(.semibold)).lineLimit(2)
                Facts([label.isEmpty ? "" : date.formatted(.dateTime.weekday(.wide)), days == 0 ? "today" : days == 1 ? "tomorrow" : days == -1 ? "yesterday" : days > 0 ? "in \(days) days" : "\(-days) days ago"])
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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

    private func column(_ title: String, _ items: [String], _ symbol: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.callout).foregroundStyle(.secondary)
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Image(systemName: symbol).font(.system(size: 10, weight: .bold)).foregroundStyle(color).frame(width: 11, alignment: .leading).accessibilityHidden(true)
                    Text(item).font(.body).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            if !pros.isEmpty { column("For", pros, "plus", .green) }
            if !cons.isEmpty { column("Against", cons, "minus", .orange) }
        }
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
                            Text(group.name).font(.callout).foregroundStyle(.secondary)
                            ForEach(Array(group.items.enumerated()), id: \.offset) { Text($0.element).font(.body.weight(.medium)) }
                        }
                        .lineLimit(1).frame(maxWidth: .infinity, alignment: .topLeading)
                    }
                }
            }
        }
    }
}
