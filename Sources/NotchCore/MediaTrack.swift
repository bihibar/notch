import Foundation

/// What an app is playing.
public struct MediaTrack: Codable, Equatable, Sendable {
    public var title: String
    public var artist: String?
    /// The app's bundle identifier.
    public var app: String?
    public var isPlaying: Bool
    /// A small JPEG. Comes once for each song, a moment after its name.
    public var art: Data?

    /// Reads a line of the helper's JSON. Nil when nothing is playing or paused.
    public init?(line: Data) {
        guard let track = try? JSONDecoder().decode(MediaTrack.self, from: line), !track.title.isEmpty else { return nil }
        self = track
    }

    public var name: String { split?.name ?? title }
    public var performer: String? { split?.performer ?? artist }

    /// Video sites put the artist in the title as well, and add to the channel's name: "Daft Punk - One More Time" by "DaftPunkVEVO".
    private var split: (performer: String, name: String)? {
        guard let artist else { return nil }
        func plain(_ text: String) -> String { text.lowercased().filter { $0.isLetter || $0.isNumber } }
        var channel = plain(artist)
        for suffix in ["vevo", "topic", "official"] where channel.hasSuffix(suffix) && channel.count > suffix.count { channel.removeLast(suffix.count) }
        for dash in [" - ", " – ", " — "] {
            guard let range = title.range(of: dash) else { continue }
            let performer = String(title[..<range.lowerBound]), name = title[range.upperBound...].trimmingCharacters(in: .whitespaces)
            if !channel.isEmpty, plain(performer) == channel, !name.isEmpty { return (performer, name) }
        }
        return nil
    }

    /// The same for as long as the song is, even when its picture comes later.
    public var key: String { title + "\n" + (artist ?? "") }
}
