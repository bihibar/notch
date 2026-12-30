@testable import NotchCore
import XCTest

final class DrawingTests: XCTestCase {
    /// Every example in the guide has to come out as what it's an example of.
    func testEveryPieceOfTheGuide() {
        let lines = Drawing.guide.split(separator: "\n").dropFirst().dropLast()
        let drawing = Drawing(lines.joined(separator: "\n"))
        XCTAssertEqual(drawing.pieces, [
            .title("Release 2.4"), .stats([.init(value: "31 h", label: "Focus time", change: "+12%")]),
            .bars([.init(label: "Mon", value: 4, text: "4"), .init(label: "Tue", value: 7, text: "7"), .init(label: "Wed", value: 5, text: "5")]),
            .line([.init(label: "Jan", value: 20, text: "20"), .init(label: "Feb", value: 26, text: "26"), .init(label: "Mar", value: 41, text: "41")]),
            .share([.init(label: "Rent", value: 1200, text: "1200"), .init(label: "Food", value: 400, text: "400"), .init(label: "Fun", value: 150, text: "150")]),
            .rank([.init(label: "Swift", value: 62, text: "62%"), .init(label: "Python", value: 24, text: "24%")]),
            .rings([.init(label: "Battery", value: 0.72, text: "72%")]), .progress(0.72, label: "Uploading"),
            .steps(["Build", "Tests", "Review", "Ship"], now: 2), .path(["Oslo", "Berlin", "Rome"]),
            .rows([.init(title: "Import", detail: "atlas", end: "2 min left")]), .list(["Milk", "Eggs", "Bread"], isNumbered: false),
            .checks([.init(title: "Call the bank", isDone: false), .init(title: "Pay rent", isDone: true)]),
            .events([.init(title: "Design review", detail: "with Rowan", end: "10:30")]), .people([.init(title: "Ana Ruiz", detail: "Design lead", end: "")]),
            .table([["Plan", "Basic", "Pro"], ["Price", "$10", "$25"]]), .icon("sun.max.fill", value: "24°", label: "Sunny in Lisbon"),
            .days([.init(name: "Mon", symbol: "cloud.rain.fill", value: "18°", low: "11°")]),
            .score([.init(label: "Reds", value: 2, text: "2"), .init(label: "Blues", value: 1, text: "1")]), .stars(4.5, label: "Dune"),
            .countdown(Drawing.date("2027-01-01 00:00")!, label: "New year"), .quote("Stay hungry.", by: "Stewart Brand"), .note("All tests passed", .good),
            .note("The disk is almost full", .warning), .code("git pull --rebase"), .link("Apple", URL(string: "https://apple.com")!), .colors([.init(hex: 0x0A84FF, name: "Blue")]),
            .tags(["swift", "macos"]), .keys(["⌘", "⇧", "4"], label: "Screenshot"), .choices(["Ship now", "Wait until Monday"]), .text("One short sentence."),
        ])
        XCTAssertEqual(drawing.pieces.count, lines.count - 2, "Two of the lines add to the one before them.")
    }

    func testWhatModelsDoAnyway() {
        XCTAssertEqual(Drawing("```\n## **Today**\n- row: Standup | 9:30\n---\n```").pieces, [.title("Today"), .rows([.init(title: "Standup", detail: "", end: "9:30")])])
        XCTAssertEqual(Drawing("Here you go: it's fine").pieces, [.text("Here you go: it's fine")])
        XCTAssertEqual(Drawing("bars: none").pieces, [.text("none")])
        XCTAssertEqual(Drawing("progress: soon").pieces, [.text("soon")])
        XCTAssertEqual(Drawing("table: A | B\ntable: 1\ntable: 1 | 2 | 3").pieces, [.table([["A", "B"], ["1", ""], ["1", "2"]])])
        XCTAssertEqual(Drawing("progress: Tests | 18/24").pieces, [.progress(0.75, label: "Tests")])
        XCTAssertEqual(Drawing("bars: Q1 $1,200 | Q2: 3.5k").pieces, [.bars([.init(label: "Q1", value: 1200, text: "$1,200"), .init(label: "Q2", value: 3500, text: "3.5k")])])
        XCTAssertEqual(Drawing("steps: |\nstat:\n:\n|||").pieces, [])
        XCTAssertEqual(Drawing("- Milk\n- Eggs").pieces, [.list(["Milk", "Eggs"], isNumbered: false)])
        XCTAssertEqual(Drawing("1. Preheat\n2. Bake").pieces, [.list(["Preheat", "Bake"], isNumbered: true)])
        XCTAssertEqual(Drawing("- [ ] Milk\n- [x] Eggs").pieces, [.checks([.init(title: "Milk", isDone: false), .init(title: "Eggs", isDone: true)])])
        XCTAssertEqual(Drawing("code: ls | wc -l").pieces, [.code("ls | wc -l")])
        XCTAssertEqual(Drawing("icon: zeppelin | 24° | Up").pieces, [.stats([.init(value: "24°", label: "Up", change: "")])])
        XCTAssertEqual(Drawing("score: Nobody knows").pieces, [.text("score: Nobody knows")])
        XCTAssertEqual(Drawing("share: A 0 | B 0").pieces, [.bars([.init(label: "A", value: 0, text: "0"), .init(label: "B", value: 0, text: "0")])])
        XCTAssertEqual(Drawing("ignore:").pieces, [])
        XCTAssertEqual(Drawing("steps: Whisk the flour | Bake").pieces, [.list(["Whisk the flour", "Bake"], isNumbered: true)])
        XCTAssertEqual(Drawing("steps: Order | *Wait for the delivery").pieces, [.checks([.init(title: "Order", isDone: true), .init(title: "Wait for the delivery", isDone: false)])])
    }

    /// A link may come from a page someone else wrote.
    func testLinksOnlyLeadToTheWeb() {
        for bad in ["javascript:alert(1).x", "file:///etc/passwd.txt", "x-apple.systempreferences:com.apple", "https://apple.com@evil.example", "slack://open.x"] {
            for piece in Drawing("link: Open | \(bad)").pieces { if case .link(_, let url) = piece { XCTFail("\(bad) became \(url)") } }
        }
        XCTAssertEqual(Drawing("link: Docs | developer.apple.com/swift").pieces, [.link("Docs", URL(string: "https://developer.apple.com/swift")!)])
    }

    /// Pieces only ever get added, and only a sentence at the end grows. Nothing else that's on screen changes.
    func testWhileItArrives() {
        let whole = "Here's your week so far.\ntitle: Week\nstat: 31 h | Focus\nstat: 9 | Merged\nbars: Mon 4 | Tue 7\ntodo: One\ndone: Two\nThat's a good week.\npick: Yes | No\n"
        var before: [Drawing.Piece] = []
        for end in 0...whole.count {
            let now = Drawing(String(whole.prefix(end)), isComplete: false).pieces
            XCTAssertGreaterThanOrEqual(now.count, before.count)
            for (old, new) in zip(before, now) {
                if case .text(let a) = old, case .text(let b) = new { XCTAssertTrue(b.hasPrefix(a)) } else { XCTAssertEqual(old, new) }
            }
            before = now
        }
        XCTAssertEqual(before, Drawing(whole).pieces)
    }

    func testWhatGoesInTheMiddle() {
        for one in ["It's sunny.", "stat: 42 | Answer", "icon: sun | 24°\ntext: No rain today.", "Which one?\npick: A | B"] { XCTAssertTrue(Drawing(one).isStatement, one) }
        for more in ["list: A | B", "text: Here it is.\ntable: A | B", "stat: 1 | A\nstat: 2 | B", "bars: A 1 | B 2"] { XCTAssertFalse(Drawing(more).isStatement, more) }
    }

    func testSaysWhatItsMaking() {
        XCTAssertEqual(Drawing("bars: Mon 4", isComplete: false).next, "Making a chart")
        XCTAssertEqual(Drawing("table: A | B\ntab", isComplete: false).next, "Making a table")
        XCTAssertNil(Drawing("It's fine", isComplete: false).next)
        XCTAssertNil(Drawing("bars: Mon 4 | Tue 5").next)
    }

    func testOnlyTheUsersVoice() {
        // Loudness in decibels for some seconds, in steps of a fiftieth. Speech goes up and down.
        func run(_ voice: inout NearVoice, _ loudness: Double, _ seconds: Double, isSpeech: Bool = true) -> Double {
            var open = 0.0
            for step in 0..<Int(seconds * 50) {
                let now = loudness + (isSpeech ? 5 * sin(Double(step) * 0.6) : 0)
                if voice.add(power: Float(pow(10, now / 20)), seconds: 0.02) == .speaking { open += 0.02 }
            }
            return open
        }
        var voice = NearVoice()
        voice.begin()
        XCTAssertEqual(run(&voice, -60, 1, isSpeech: false), 0)
        XCTAssertGreaterThan(run(&voice, -28, 2), 1.6)
        _ = run(&voice, -60, 1, isSpeech: false)
        // Someone across the room, for as long as they like.
        XCTAssertEqual(run(&voice, -46, 5), 0)
        _ = run(&voice, -60, 1, isSpeech: false)
        // The user again, a little quieter.
        XCTAssertGreaterThan(run(&voice, -32, 1), 0.7)
        _ = run(&voice, -60, 1, isSpeech: false)
        // The next conversation: others first, and still not the user.
        voice.begin()
        XCTAssertEqual(run(&voice, -46, 1), 0)
        // But a user who moved away isn't locked out.
        _ = run(&voice, -60, 0.5, isSpeech: false)
        _ = run(&voice, -45, 1)
        XCTAssertGreaterThan(run(&voice, -43, 1), 0.4)
    }

    func testWhatIsMeantForIt() {
        XCTAssertFalse(LiveTalk.isMeant("um", isOver: true, after: "Done."))
        XCTAssertFalse(LiveTalk.isMeant("okay thanks", isOver: true, after: "Done."))
        XCTAssertTrue(LiveTalk.isMeant("okay", isOver: true, after: "Shall I send it?"))
        XCTAssertFalse(LiveTalk.isMeant("so what", isOver: false, after: "Done."))
        XCTAssertTrue(LiveTalk.isMeant("so what about", isOver: false, after: "Done."))
        XCTAssertTrue(LiveTalk.isMeant("Tuesday", isOver: true, after: "Done."))
        XCTAssertTrue(LiveTalk.isMeant("close", isOver: true, after: "Done."))
        XCTAssertTrue(Assistant.isForSomeoneElse("ignore:"))
        XCTAssertFalse(Assistant.isForSomeoneElse("Ignore that file."))
    }
}
