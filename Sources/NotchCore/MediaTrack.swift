import Foundation

/// What an app is playing.
public struct MediaTrack: Codable, Equatable, Sendable {
    public var title: String
    public var artist: String?
    /// The app's bundle identifier.
    public var app: String?
    public var isPlaying: Bool

    public init(title: String, artist: String? = nil, app: String? = nil, isPlaying: Bool = true) {
        self.title = title
        self.artist = artist
        self.app = app
        self.isPlaying = isPlaying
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
}

/// Something that plays: an app, or the one tab of a browser it speaks for.
public struct MediaPlayer: Equatable, Identifiable, Sendable {
    /// Its process.
    public var id: Int
    public var track: MediaTrack
    /// The same for as long as the song is.
    public var song: String
    /// The one macOS passes commands to.
    public var isCurrent: Bool

    public init(id: Int, track: MediaTrack, song: String = "", isCurrent: Bool = false) {
        self.id = id
        self.track = track
        self.song = song
        self.isCurrent = isCurrent
    }

    static let scriptable: Set<String> = ["com.spotify.client", "com.apple.Music"]
    /// Takes commands itself, whether or not it's current.
    public var isScriptable: Bool { track.app.map(Self.scriptable.contains) ?? false }
    public var isControllable: Bool { isCurrent || isScriptable }
}

/// A line from the helper.
public enum MediaNews: Equatable, Sendable {
    case players([MediaPlayer])
    /// A small JPEG, a moment after the song's name.
    case art(player: Int, song: String, Data)

    public init?(line: Data) {
        guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { return nil }
        if let players = object["players"] as? [[String: Any]] {
            self = .players(players.compactMap { item in
                guard let id = item["player"] as? Int, let title = item["title"] as? String, !title.isEmpty else { return nil }
                return MediaPlayer(id: id, track: MediaTrack(title: title, artist: item["artist"] as? String, app: item["app"] as? String, isPlaying: item["isPlaying"] as? Bool ?? false),
                                   song: item["song"] as? String ?? title, isCurrent: item["isFirst"] as? Bool ?? false)
            })
        } else if let id = object["player"] as? Int, let song = object["song"] as? String, let art = (object["art"] as? String).flatMap({ Data(base64Encoded: $0) }) {
            self = .art(player: id, song: song, art)
        } else { return nil }
    }
}

/// A browser tab that makes sound. Browsers tell macOS about only one of theirs.
public struct SoundTab: Equatable, Sendable {
    public var title: String
    /// "YouTube", when the title ends in it.
    public var site: String?

    /// From what a browser calls the tab. Nil if it's quiet.
    public init?(label: String) {
        guard let end = [" – Audio playing", " - Audio playing"].compactMap({ label.range(of: $0)?.lowerBound }).first else { return nil }
        var title = String(label[..<end])
        // "(3) A song - YouTube"
        title = title.replacingOccurrences(of: #"^\(\d+\+?\) "#, with: "", options: .regularExpression)
        for dash in [" - ", " | ", " – "] {
            if let last = title.range(of: dash, options: .backwards), ["YouTube", "YouTube Music", "Spotify", "SoundCloud", "Twitch", "Netflix", "Vimeo", "Bandcamp"].contains(String(title[last.upperBound...])) {
                site = String(title[last.upperBound...])
                title = String(title[..<last.lowerBound])
                break
            }
        }
        self.title = title
    }

    /// The tab macOS already knows about.
    public func isSame(as track: MediaTrack) -> Bool { title == track.title || title.contains(track.title) || track.title.contains(title) && !title.isEmpty }
}
