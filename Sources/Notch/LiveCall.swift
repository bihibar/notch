import AVFoundation
import NotchCore

/// The words of a call while it goes on, from Apple's recognizer. Lines are only put together while someone's looking at them.
@available(macOS 26.0, *)
@MainActor
final class LiveCall: ObservableObject {
    struct Line: Equatable, Identifiable {
        var id: Int
        /// Nil for the user.
        var speaker: String?
        var text: String
        /// The same person as the line before.
        var isMore: Bool
    }

    @Published private(set) var lines: [Line] = []
    /// What each side is saying right now. It may still change.
    @Published private(set) var mine = ""
    @Published private(set) var theirs = ""

    var isShown = false { didSet { if isShown, !oldValue { refresh() } } }

    let myStream: SpeechStream
    let theirStream: SpeechStream
    private var heard = CallHearing(mine: [], theirs: [])
    /// The last few minutes. Lines before that are done, so a long call takes no more work than a short one.
    private var recent = CallHearing(mine: [], theirs: [])
    private var done: [CallTranscript.Line] = []
    private var tentative = ["", ""]
    private var work: [Task<Bool, Never>] = []
    private let speakers: SpeakerWatch?

    init(locale: Locale, words: [String], speakers: SpeakerWatch?) {
        self.speakers = speakers
        myStream = SpeechStream(locale: locale, words: words, isCall: true)
        theirStream = SpeechStream(locale: locale, words: words, isCall: true)
        work = [follow(myStream, isUser: true), follow(theirStream, isUser: false)]
    }

    /// The words on both sides, as soon as the last ones are in. Nil when part of the call was missed.
    func finish() async -> CallHearing? {
        myStream.finish()
        theirStream.finish()
        let limit = Task { [myStream, theirStream] in
            try await Task.sleep(for: .seconds(6))
            myStream.cancel()
            theirStream.cancel()
        }
        var isWhole = true
        for task in work { isWhole = await task.value && isWhole }
        limit.cancel()
        tentative = ["", ""]
        refresh()
        return isWhole ? heard : nil
    }

    private func follow(_ stream: SpeechStream, isUser: Bool) -> Task<Bool, Never> {
        Task { [weak self] in
            do {
                for try await piece in stream.pieces { self?.add(piece, isUser: isUser) }
                return true
            } catch { return false }
        }
    }

    private func add(_ piece: SpeechStream.Piece, isUser: Bool) {
        tentative[isUser ? 0 : 1] = piece.isFinal ? "" : piece.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if piece.isFinal {
            if isUser { heard.mine += piece.words; recent.mine += piece.words } else { heard.theirs += piece.words; recent.theirs += piece.words }
        }
        guard isShown else { return }
        if piece.isFinal { refresh() } else { showTentative() }
    }

    private func showTentative() {
        // Without headphones the microphone hears them too.
        let nearby = tentative[1] + " " + (lines.last { $0.speaker != nil }?.text ?? "")
        let mine = CallTranscript.overlap(tentative[0], nearby) >= 0.6 ? "" : tentative[0]
        if mine != self.mine { self.mine = mine }
        if tentative[1] != theirs { theirs = tentative[1] }
    }

    private func refresh() {
        Task {
            let names = (await speakers?.soFar() ?? SpeakerNames()).learned(theirs: heard.theirs, mine: heard.mine)
            settle(names)
            let all = done + lines(of: recent, names)
            var shown: [Line] = []
            for line in all { shown.append(Line(id: shown.count, speaker: line.speaker, text: line.text, isMore: shown.last.map { $0.speaker == line.speaker } ?? false)) }
            if shown != lines { lines = shown }
            showTentative()
        }
    }

    private func settle(_ names: SpeakerNames) {
        let end = max(recent.mine.last?.end ?? 0, recent.theirs.last?.end ?? 0), start = min(recent.mine.first?.start ?? end, recent.theirs.first?.start ?? end)
        guard end - start > 240 else { return }
        let cut = end - 120
        done += lines(of: CallHearing(mine: recent.mine.filter { $0.start < cut }, theirs: recent.theirs.filter { $0.start < cut }), names)
        recent = CallHearing(mine: recent.mine.filter { $0.start >= cut }, theirs: recent.theirs.filter { $0.start >= cut })
    }

    private func lines(of hearing: CallHearing, _ names: SpeakerNames) -> [CallTranscript.Line] {
        CallHearing(mine: hearing.mine, theirs: hearing.theirs, turns: names.glimpses)
            .lines(start: .distantPast, names: Dictionary(uniqueKeysWithValues: names.people.map { ($0, $0) }))
    }
}
