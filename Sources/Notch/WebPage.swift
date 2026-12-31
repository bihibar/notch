import Foundation
import NotchCore

/// Reads a page without a browser: no scripts, no sign-ins, just its text.
enum WebPage {
    private static let session: URLSession = {
        let settings = URLSessionConfiguration.ephemeral
        settings.timeoutIntervalForRequest = 8
        settings.httpShouldSetCookies = false
        return URLSession(configuration: settings)
    }()

    static func read(_ url: URL) async throws -> String {
        guard let (data, response) = try? await session.data(from: url), let response = response as? HTTPURLResponse, response.statusCode < 400 else {
            throw ToolError("The page couldn't be read this way. It may need the user's browser.")
        }
        guard response.mimeType?.hasPrefix("text/") == true || response.mimeType?.contains("json") == true else { throw ToolError("That isn't a page of text.") }
        let text = PageText.plain(String(decoding: data.prefix(1_500_000), as: UTF8.self))
        guard text.count > 80 else { throw ToolError("The page has no readable text without a browser. Open it with open_url if the user wants to see it.") }
        return String(text.prefix(6000))
    }

    private static func data(_ url: URL?) async -> Data? {
        guard let url, let (data, response) = try? await session.data(from: url), (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return data
    }

    /// Only the name of the place leaves the Mac.
    static func weather(in place: String, show: Forecast.Part, day: String) async throws -> String {
        guard let found = await data(Forecast.search(place)) else { throw ToolError("The weather service couldn't be reached. Search the web instead.") }
        guard let spot = Forecast.spot(in: found, for: place) else { throw ToolError("No place called \(place) was found.") }
        return try await weather(at: spot, show: show, day: day)
    }

    static func weather(at spot: Forecast.Spot, show: Forecast.Part, day: String) async throws -> String {
        let isFahrenheit = UnitTemperature(forLocale: .current) == .fahrenheit
        guard let answer = await data(Forecast.address(spot, isFahrenheit: isFahrenheit)),
              let lines = Forecast.lines(from: answer, place: spot.name, show: show, day: day, isFahrenheit: isFahrenheit) else { throw ToolError("There's no forecast for that. It goes one week ahead. Search the web instead.") }
        return lines
    }

    static func convert(_ amount: Double, from: String, to: String) async throws -> String {
        guard let answer = await data(Currency.address(from)), let line = Currency.line(from: answer, amount: amount, from: from, to: to) else { throw ToolError("No rate was found. Search the web instead.") }
        return line
    }
}
