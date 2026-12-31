import Foundation

/// The weather from Open-Meteo, which is free and needs no account, written as pieces the assistant can pass on as they are.
public enum Forecast {
    public struct Spot: Equatable, Sendable {
        public var name: String, latitude: Double, longitude: Double
        public init(name: String, latitude: Double, longitude: Double) { (self.name, self.latitude, self.longitude) = (name, latitude, longitude) }
    }

    /// Where to ask about a place. "Portland, Oregon" is looked up by its first part.
    public static func search(_ place: String) -> URL? {
        var address = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")
        address?.queryItems = [.init(name: "name", value: words(place).first ?? place), .init(name: "count", value: "10")]
        return address?.url
    }

    private static func words(_ place: String) -> [String] { place.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }

    /// The best known place of that name, or the one in the region or country that was named too.
    public static func spot(in data: Data, for place: String) -> Spot? {
        struct Answer: Decodable { struct Place: Decodable { var name: String, latitude: Double, longitude: Double, country: String?, country_code: String?, admin1: String? }; var results: [Place]? }
        guard let all = (try? JSONDecoder().decode(Answer.self, from: data))?.results else { return nil }
        let more = words(place).dropFirst().map { $0.lowercased() }
        let match = all.first { one in more.contains { [one.country, one.country_code, one.admin1].compactMap { $0?.lowercased() }.contains($0) } } ?? all.first
        return match.map { Spot(name: $0.name, latitude: $0.latitude, longitude: $0.longitude) }
    }

    public static func address(_ spot: Spot, isFahrenheit: Bool) -> URL? {
        var address = URLComponents(string: "https://api.open-meteo.com/v1/forecast")
        address?.queryItems = [
            .init(name: "latitude", value: "\(spot.latitude)"), .init(name: "longitude", value: "\(spot.longitude)"), .init(name: "timezone", value: "auto"), .init(name: "forecast_days", value: "7"),
            .init(name: "current", value: "temperature_2m,apparent_temperature,relative_humidity_2m,weather_code,wind_speed_10m,is_day"),
            .init(name: "hourly", value: "temperature_2m,weather_code,precipitation_probability,is_day"),
            .init(name: "daily", value: "weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max,sunrise,sunset"),
        ] + (isFahrenheit ? [.init(name: "temperature_unit", value: "fahrenheit"), .init(name: "wind_speed_unit", value: "mph")] : [])
        return address?.url
    }

    private struct Answer: Decodable {
        struct Now: Decodable { var time: String, temperature_2m: Double, apparent_temperature: Double, relative_humidity_2m: Double, weather_code: Int, wind_speed_10m: Double, is_day: Int }
        struct Hours: Decodable { var time: [String], temperature_2m: [Double?], weather_code: [Int?], precipitation_probability: [Double?], is_day: [Int?] }
        struct Days: Decodable { var time: [String], weather_code: [Int?], temperature_2m_max: [Double?], temperature_2m_min: [Double?], precipitation_probability_max: [Double?], sunrise: [String], sunset: [String] }
        var timezone: String, current: Now, hourly: Hours, daily: Days
    }

    /// Only what was asked for, so that all of it can be passed on.
    public enum Part: String, Sendable { case day, week, sun }

    /// Today is now and the next hours. Another day is that day's hours.
    public static func lines(from data: Data, place: String, show: Part = .day, day: String = "", isFahrenheit: Bool = false) -> String? {
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data), let first = answer.daily.time.first else { return nil }
        let now = answer.current, hourly = answer.hourly, daily = answer.daily, today = String(now.time.prefix(10))
        let asked = day.isEmpty ? today : String(day.prefix(10))
        guard let chosen = daily.time.firstIndex(of: asked) ?? (day.isEmpty ? daily.time.firstIndex(of: first) : nil), chosen < daily.temperature_2m_max.count, chosen < daily.temperature_2m_min.count else { return nil }
        func degrees(_ value: Double?) -> String { value.map { "\(Int($0.rounded()))°" } ?? "" }
        if show == .sun { return chosen < daily.sunrise.count && chosen < daily.sunset.count ? "sun: \(daily.sunrise[chosen].suffix(5)) | \(daily.sunset[chosen].suffix(5)) | \(answer.timezone)" : nil }
        if show == .week {
            return (["title: \(place)"] + daily.time.indices.compactMap { index -> String? in
                guard index < daily.temperature_2m_max.count, index < daily.temperature_2m_min.count, index < daily.weather_code.count,
                      let high = daily.temperature_2m_max[index], let low = daily.temperature_2m_min[index] else { return nil }
                let symbol = sky(daily.weather_code[index] ?? 3, isDay: true).symbol
                return "forecast: \(daily.time[index] == today ? "Today" : weekday(daily.time[index])) | \(symbol) | \(Int(low.rounded())) | \(Int(high.rounded()))"
            }).joined(separator: "\n")
        }
        var lines: [String] = []
        let high = degrees(daily.temperature_2m_max[chosen]), low = degrees(daily.temperature_2m_min[chosen])
        if asked == today {
            let sky = sky(now.weather_code, isDay: now.is_day == 1)
            lines.append("weather: \(place) | \(sky.symbol) | \(degrees(now.temperature_2m)) | \(sky.name) | \(high) | \(low)")
        } else {
            let sky = sky(daily.weather_code[chosen] ?? 3, isDay: true)
            lines.append("weather: \(place), \(weekday(asked)) | \(sky.symbol) | \(high) | \(sky.name) | \(high) | \(low)")
        }
        // Six hours, two apart: the next twelve, or a whole day.
        let hours = hourly.time.indices.filter { asked == today ? hourly.time[$0] > now.time : hourly.time[$0].hasPrefix(asked) && hourly.time[$0].suffix(5) >= "08:00" }
        for index in stride(from: 0, to: min(12, hours.count), by: 2).map({ hours[$0] }) where index < hourly.weather_code.count && index < hourly.temperature_2m.count {
            let sky = sky(hourly.weather_code[index] ?? 3, isDay: index >= hourly.is_day.count || hourly.is_day[index] != 0), rain = index < hourly.precipitation_probability.count ? hourly.precipitation_probability[index] : nil
            lines.append("hour: \(hourly.time[index].suffix(5)) | \(sky.symbol) | \(degrees(hourly.temperature_2m[index]))" + (rain.map { " | \(Int($0))%" } ?? ""))
        }
        if asked == today {
            // The hours shown may end before the evening.
            let later = hours.dropFirst(12).filter { hourly.time[$0].hasPrefix(today) && $0 < hourly.precipitation_probability.count }.enumerated().filter { $0.offset % 3 == 0 }.map { "\(hourly.time[$0.element].suffix(5)) \(Int(hourly.precipitation_probability[$0.element] ?? 0))%" }
            lines.append("(Only if asked: feels like \(degrees(now.apparent_temperature)), humidity \(Int(now.relative_humidity_2m))%, wind \(Int(now.wind_speed_10m.rounded())) \(isFahrenheit ? "mph" : "km/h")\(later.isEmpty ? "" : ", chance of rain later " + later.joined(separator: ", ")).)")
        }
        return lines.joined(separator: "\n")
    }

    private static func weekday(_ day: String) -> String {
        guard let date = Drawing.date(day) else { return day }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "EEE"
        return formatter.string(from: date)
    }

    /// The weather's number, as the world's weather services use it.
    static func sky(_ code: Int, isDay: Bool) -> (symbol: String, name: String) {
        switch code {
        case 0: (isDay ? "sun" : "night", isDay ? "Sunny" : "Clear")
        case 1: (isDay ? "sun" : "night", isDay ? "Mostly sunny" : "Mostly clear")
        case 2: (isDay ? "partly" : "cloudynight", "Partly cloudy")
        case 45, 48: ("fog", "Fog")
        case 51...57: ("drizzle", "Drizzle")
        case 61, 80: ("rain", "Light rain")
        case 62...67, 81: ("rain", "Rain")
        case 82: ("rain", "Heavy rain")
        case 71...77, 85, 86: ("snow", "Snow")
        case 95...99: ("storm", "Thunderstorm")
        default: ("cloud", "Cloudy")
        }
    }
}

/// Today's exchange rates, also free and without an account.
public enum Currency {
    /// Only a currency's three letters get into the address.
    public static func address(_ code: String) -> URL? {
        let code = code.uppercased()
        guard code.count == 3, code.allSatisfy({ $0.isASCII && $0.isLetter }) else { return nil }
        return URL(string: "https://open.er-api.com/v6/latest/\(code)")
    }

    public static func line(from data: Data, amount: Double, from: String, to: String) -> String? {
        struct Answer: Decodable { var rates: [String: Double] }
        guard amount.isFinite, let rate = (try? JSONDecoder().decode(Answer.self, from: data))?.rates[to.uppercased()] else { return nil }
        // Next to nothing needs more digits than money has.
        let result = amount * rate, text = abs(result) < 0.1 && result != 0 ? String(format: "%.5f", result) : Everyday.write(result, "")
        return "convert: \(Everyday.write(amount, "")) \(from.uppercased()) | \(text) \(to.uppercased())"
    }
}
