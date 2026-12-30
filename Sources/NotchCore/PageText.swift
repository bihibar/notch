import Foundation

public enum PageText {
    /// The words of an HTML page, one block per line.
    public static func plain(_ html: String) -> String {
        var text = html
        for (pattern, new) in [(#"(?is)<(script|style|noscript|svg|head|nav|footer)\b.*?</\1\s*>"#, " "), (#"(?s)<!--.*?-->"#, " "),
                               (#"(?i)<(br|/p|/div|/li|/h[1-6]|/tr|/section|/article)\b[^>]*>"#, "\n"), (#"(?s)<[^>]*>"#, " ")] {
            text = text.replacingOccurrences(of: pattern, with: new, options: .regularExpression)
        }
        for (code, character) in [("&nbsp;", " "), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&rsquo;", "’"), ("&amp;", "&")] {
            text = text.replacingOccurrences(of: code, with: character)
        }
        return text.split(separator: "\n").map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }.filter { !$0.isEmpty }.joined(separator: "\n")
    }
}
