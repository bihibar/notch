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
}
