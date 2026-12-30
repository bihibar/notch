import Foundation

/// One app's use of the Mac's audio right now.
public struct AudioUse: Equatable, Sendable {
    public var app: String
    public var input: Bool
    public var output: Bool
    /// The app is only for calls, or has a meeting open.
    public var isMeeting: Bool
    public init(app: String, input: Bool, output: Bool, isMeeting: Bool = false) {
        self.isMeeting = isMeeting
        self.app = app
        self.input = input
        self.output = output
    }
}

/// Decides when a call starts and ends: an app that both listens and plays for a few seconds is on a call. In a meeting listening is
/// enough, because nothing plays until someone else is there.
public struct CallDetector: Sendable {
    public enum Change: Equatable, Sendable { case started(app: String), ended(app: String) }

    /// Sound both ways could still be something else, such as dictating with music on.
    static let startDelay = 2.0
    static let meetingStartDelay = 0.0
    static let endDelay = 3.0
    /// Muted and alone, a meeting is as quiet as one that's over.
    static let quietMeetingDelay = 20.0
    /// How long an app that only listens may take to show that it's a meeting.
    static let doubtDelay = 20.0
    /// Some apps stop listening while muted, so a call with sound still coming in gets longer.
    static let mutedDelay = 90.0

    public private(set) var app: String?
    private var candidates: [String: Date] = [:]
    private var listeners: [String: Date] = [:]
    private var isInDoubt = false
    private var quietSince: Date?
    private var mutedSince: Date?

    public init() {}

    /// When to look again even if nothing changes. Nil while there's nothing to wait for.
    public var isWaiting: Bool { !candidates.isEmpty || isInDoubt || quietSince != nil || mutedSince != nil }

    public mutating func update(_ uses: [AudioUse], now: Date) -> Change? {
        if let app {
            let use = uses.first { $0.app == app }
            let isListening = use?.input == true, isPlaying = use?.output == true
            quietSince = isListening || isPlaying ? nil : quietSince ?? now
            mutedSince = isListening ? nil : mutedSince ?? now
            guard quietSince.map({ now.timeIntervalSince($0) >= (use?.isMeeting == true ? Self.quietMeetingDelay : Self.endDelay) }) == true
                || mutedSince.map({ now.timeIntervalSince($0) >= Self.mutedDelay }) == true else { return nil }
            self = CallDetector()
            return .ended(app: app)
        }
        listeners = Dictionary(uniqueKeysWithValues: uses.filter { $0.input && !$0.output && !$0.isMeeting }.map { ($0.app, listeners[$0.app] ?? now) })
        isInDoubt = listeners.values.contains { now.timeIntervalSince($0) < Self.doubtDelay }
        let active = uses.filter { $0.input && ($0.output || $0.isMeeting) }.map(\.app), meetings = Set(uses.filter(\.isMeeting).map(\.app))
        candidates = candidates.filter { active.contains($0.key) }
        for app in active where candidates[app] == nil { candidates[app] = now }
        guard let first = candidates.min(by: { ($0.value, $0.key) < ($1.value, $1.key) }),
              now.timeIntervalSince(first.value) >= (meetings.contains(first.key) ? Self.meetingStartDelay : Self.startDelay) else { return nil }
        candidates = [:]
        app = first.key
        return .started(app: first.key)
    }
}

public enum CallApp {
    /// Things that listen without being a call: this app, dictation, other note takers.
    private static let ignored = ["com.bihibar.notch", "com.granola", "com.apple.CoreSpeech", "com.apple.assistantd", "com.apple.Siri",
                                  "com.apple.VoiceMemos", "com.apple.QuickTimePlayerX", "com.apple.garageband", "com.apple.logic",
                                  "com.obsproject", "com.anthropic.claudefordesktop", "com.conductor.app", "com.apple.replayd",
                                  "com.electron.wispr-flow", "com.superwhisper"]

    /// Apps that listen only during a call.
    public static func isOnlyForCalls(_ app: String) -> Bool {
        ["us.zoom.xos", "com.microsoft.teams2", "com.microsoft.teams", "com.apple.FaceTime", "com.cisco.webexmeetingsapp", "Cisco-Systems.Spark",
         "com.hnc.Discord", "com.tinyspeck.slackmacgap"].contains(app)
    }

    /// Chromium adds this to the title while a page uses the microphone or camera. The meeting's own title stays after it's been left.
    public static func isCapturing(window title: String) -> Bool {
        title.range(of: #"[-–] (?:Camera|Microphone)\b.*\brecording\b"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// What a window with this title is a meeting in, or nil.
    public static func meeting(inWindow title: String) -> String? {
        let services = [(#"^Meet\s*[-–—]\s*\S"#, "Google Meet"), (#"^Zoom (?:Meeting|Webinar)|\bZoom Meeting\b"#, "Zoom"),
                        (#"\b(?:Meeting|Call|Calling)\b.*\| Microsoft Teams"#, "Teams"), (#"\bWhereby\b"#, "Whereby"), (#"\bJitsi Meet\b"#, "Jitsi"), (#"\bHuddle\b.*\bSlack\b"#, "Slack")]
        return services.first { title.range(of: $0.0, options: .regularExpression) != nil }?.1
    }

    /// The app a helper process belongs to, or nil when it can't be a call.
    public static func owner(of bundle: String) -> String? {
        if bundle.isEmpty || ignored.contains(where: { bundle == $0 || bundle.hasPrefix($0 + ".") }) { return nil }
        switch bundle {
        case "com.apple.avconferenced", "com.apple.TelephonyUtilities", "com.apple.FaceTime": return "com.apple.FaceTime"
        case "com.apple.WebKit.GPU": return "com.apple.Safari"
        default: break
        }
        if let helper = bundle.range(of: ".helper", options: .caseInsensitive) { return String(bundle[..<helper.lowerBound]) }
        return bundle
    }
}

/// What was said on a call, as text only.
public struct CallTranscript: Equatable, Sendable {
    public struct Line: Equatable, Sendable {
        /// Nil for the user.
        public var speaker: String?
        public var isUser: Bool { speaker == nil }
        public var text: String
        public var start: Date
        public var end: Date
        public init(speaker: String?, text: String, start: Date, end: Date) {
            self.speaker = speaker
            self.text = text
            self.start = start
            self.end = end
        }
    }

    /// When it isn't known which of the others it was.
    public static let other = "Them"

    public var app: String
    public var start: Date
    public private(set) var lines: [Line] = []

    public init(app: String, start: Date) {
        self.app = app
        self.start = start
    }

    /// The same call with its lines put right.
    public func with(_ lines: [Line]) -> CallTranscript {
        var copy = self
        copy.lines = lines
        return copy
    }

    public mutating func add(_ line: Line) {
        var line = line
        line.text = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.text.isEmpty else { return }
        lines.insert(line, at: lines.lastIndex { $0.start <= line.start }.map { $0 + 1 } ?? 0)
    }

    /// Someone else spoke. Otherwise it was a voice note or a microphone test.
    public var isCall: Bool { lines.contains { !$0.isUser } }

    /// Without headphones the microphone hears the other side too. Those lines are dropped, and runs by one speaker joined.
    public var cleaned: [Line] {
        let others = lines.filter { !$0.isUser }
        var result: [Line] = []
        for line in lines {
            if line.isUser {
                let nearby = others.filter { $0.start < line.end.addingTimeInterval(2) && $0.end > line.start.addingTimeInterval(-2) }
                if Self.overlap(line.text, nearby.map(\.text).joined(separator: " ")) >= 0.7 { continue }
            }
            if let last = result.last, last.speaker == line.speaker, line.start.timeIntervalSince(last.end) < 20 {
                result[result.count - 1].text += " " + line.text
                result[result.count - 1].end = max(last.end, line.end)
            } else {
                result.append(line)
            }
        }
        return result
    }

    /// How much of the first text's wording is in the second.
    public static func overlap(_ text: String, _ other: String) -> Double {
        func words(_ text: String) -> [String] { text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init) }
        let mine = words(text), theirs = Set(words(other))
        // Short replies such as "yes" are often said by both.
        guard mine.count >= 3 else { return 0 }
        return Double(mine.filter(theirs.contains).count) / Double(mine.count)
    }

    public var plainText: String {
        cleaned.map { line in
            let s = max(0, Int(line.start.timeIntervalSince(start)))
            let time = s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s % 3600 / 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
            return "[\(time)] \(line.speaker ?? "You"): \(line.text)"
        }.joined(separator: "\n\n")
    }

    /// `notes` is Claude's reply: a title on the first line, then the summary.
    public func document(notes: String?, date: String) -> (title: String, text: String) {
        let parts = (notes ?? "").trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "\n", maxSplits: 1).map(String.init)
        let title = parts.first.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "#*\" ")) }.flatMap { $0.isEmpty ? nil : $0 }
            ?? "\(app) call"
        var text = "# \(title)\n\n\(app), \(date)\n\n"
        if parts.count > 1 { text += parts[1].trimmingCharacters(in: .whitespacesAndNewlines) + "\n\n" }
        return (title, text + "## Transcript\n\n" + plainText + "\n")
    }

    public static func fileName(title: String, date: String) -> String {
        let safe = String(title.map { "/:\\\n\r\0".contains($0) ? "-" : $0 }.prefix(80))
        return "\(date) \(safe).md"
    }
}
