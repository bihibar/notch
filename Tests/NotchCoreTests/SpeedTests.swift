import XCTest
@testable import NotchCore

final class QuickCommandTests: XCTestCase {
    func testPlainRequests() {
        func parse(_ text: String) -> QuickCommand? { QuickCommand.parse(text) }
        XCTAssertEqual(parse("can u open slack for me"), .init("open_app", ["name": "slack"]))
        XCTAssertEqual(parse("Open Visual Studio Code."), .init("open_app", ["name": "Visual Studio Code"]))
        XCTAssertEqual(parse("set a timer for 10 minutes"), .init("set_timer", ["seconds": "600"]))
        XCTAssertEqual(parse("30 second timer"), .init("set_timer", ["seconds": "30"]))
        for spoken in ["Can you keep a timer for five seconds", "can you set an alarm for after five seconds?", "5-second timer", "wake me up in five seconds"] {
            XCTAssertEqual(parse(spoken), .init("set_timer", ["seconds": "5"]), spoken)
        }
        XCTAssertEqual(parse("timer for twenty five minutes"), .init("set_timer", ["seconds": "1500"]))
        XCTAssertEqual(parse("pause the music"), .init("control_music", ["action": "pause"]))
        let sent = QuickCommand("app_message", ["app": "Slack", "person": "rowan", "text": "this is a test"])
        XCTAssertEqual(parse("okay can u text rowan in slack saying this is a test"), sent)
        XCTAssertEqual(parse("open slack and dm rowan saying this is a test"), sent)
        XCTAssertEqual(parse("my twitter is open in the browser, can u text jonaathan saying hey this is what im building"),
                       .init("app_message", ["app": "Twitter", "person": "jonaathan", "text": "hey this is what im building"]))
        XCTAssertEqual(parse("tell Rowan Rai on Slack that I'm late, sorry!")?.values["text"], "I'm late, sorry!")
    }

    func testAnythingElseGoesToClaude() {
        for text in [
            "okay can u not text rowan in slack saying this is a test", "don't text rowan in slack saying hi", "should i text rowan in slack saying hi",
            "text him in slack saying hi", "text rowan in slack saying this", "text rowan in slack about the launch", "open slack and dm rowan regarding this",
            "text rowan in slack saying i'm late and then open conductor", "text rowan and sam in slack saying hi", "open slack and dm rowan hello",
            "text rowan saying hi", "text rowan in slack saying good morning in french", "open the last file", "open my notes", "open youtube.com",
            "open slack and find the budget", "set a timer", "five minutes", "set two timers for five minutes", "how long is a 10 minute timer", "why did you open slack", "text rowan in slack saying hi\nand more",
        ] { XCTAssertNil(QuickCommand.parse(text), text) }
    }
}

/// A chat app that reacts after a delay, like a real one.
@MainActor
private final class FakeChat: ChatApp {
    var room = "general (Channel) - Acme - Slack", people = ["Rowan Rai"], field = "", query = "", isSwitching = false
    var sent: [String] = [], delay = 0.05, asked: [String] = [], opens: String?, drafts = "", dropsText = false, isDenied = false

    private func later(_ change: @escaping @MainActor () -> Void) {
        let delay = delay
        Task { @MainActor in try? await Task.sleep(for: .seconds(delay)); change() }
    }
    func title() -> String { room }
    func focus() -> (id: Int, isField: Bool, value: String) { isSwitching ? (2, true, query) : (1, true, field) }
    func texts() async -> [String] { ["1 textarea \(query)"] + (query.isEmpty ? [] : people.filter { $0.lowercased().hasPrefix(query.lowercased()) }.map { "2 row \($0) (away)" }) }
    func type(_ text: String) async { later { if self.isSwitching { self.query = text } else if !self.dropsText { self.field += text } } }
    func approve(_ text: String, to conversation: String) async throws {
        guard AppRules.isCritical(text: text) else { return }
        asked.append(text)
        if isDenied { throw ToolError(ToolError.declined) }
    }
    func key(_ name: String, _ modifiers: Set<String>) throws {
        later { [self] in
            switch name {
            case "k": isSwitching = true; query = ""
            case "escape": isSwitching = false
            case "return" where isSwitching: isSwitching = false; room = opens ?? "\(people[0]) (DM) - Acme - Slack"; field = drafts
            case "return": sent.append("\(room): \(field)"); field = ""
            default: break
            }
        }
    }
}

@MainActor
final class MessageFlowTests: XCTestCase {
    private func attempt(_ app: FakeChat, _ text: String = "this is a test") async -> String {
        do { return try await MessageFlow.send(text, to: "rowan", in: app, patience: 0.4) } catch let error as MessageFlow.NotSent { return "not sent: \(error.reason)" } catch {
            return "stopped"
        }
    }

    func testSendsQuickly() async {
        let app = FakeChat(), start = Date()
        let reply = await attempt(app)
        XCTAssertEqual(reply, "Sent to Rowan Rai (DM).")
        XCTAssertEqual(app.sent, ["Rowan Rai (DM) - Acme - Slack: this is a test"])
        XCTAssertTrue(app.asked.isEmpty)
        let took = Date().timeIntervalSince(start)
        print("message flow took", took, "with an app that needs 0.05 s for each of 6 steps")
        XCTAssertLessThan(took, 1.5)
    }

    func testNeverSendsToTheWrongPlace() async {
        let two = FakeChat(); two.people = ["Rowan Rai", "Rowan Shah"]
        let nobody = FakeChat(); nobody.people = ["Sam Lee"]
        let channel = FakeChat(); channel.opens = "rowan-project (Channel) - Acme - Slack"
        let group = FakeChat(); group.opens = "Rowan Rai, Sam Lee (DM) - Acme - Slack"
        let other = FakeChat(); other.opens = "Sam Lee (DM) - Acme - Slack"
        let draft = FakeChat(); draft.drafts = "half a thought"
        let dropped = FakeChat(); dropped.dropsText = true
        for app in [two, nobody, channel, group, other, draft, dropped] {
            let reply = await attempt(app)
            XCTAssertTrue(reply.hasPrefix("not sent"), reply)
            try? await Task.sleep(for: .seconds(0.1))
            XCTAssertTrue(app.sent.isEmpty, reply)
        }
    }

    func testCriticalMessagesAreAskedAbout() async {
        let app = FakeChat(); app.isDenied = true
        let reply = await attempt(app, "I'm resigning today")
        XCTAssertEqual(reply, "stopped")
        XCTAssertEqual(app.asked.count, 1)
        XCTAssertTrue(app.sent.isEmpty)
    }
}

final class ReadingWhileItArrivesTests: XCTestCase {
    /// However an answer is cut up, it's drawn as if it had been read from the start each time.
    func testAnAnswerInPieces() {
        let whole = "Here's **what** changed\n\nstat: 31 h | Focus\nstat: 4 | Meetings\r\n- one 👩‍👩‍👧 thing\n- another\n\n```\ntable: Plan | Basic\ntable: Price | $10\npick: Ship | Wait\nDone, é as well."
        for size in [1, 3, 7, 40] {
            var reader = Drawing.Reader(), text = ""
            for character in whole {
                text.append(character)
                guard text.count % size == 0 else { continue }
                XCTAssertEqual(reader.drawing(of: text, isComplete: false), Drawing(text, isComplete: false))
            }
            XCTAssertEqual(reader.drawing(of: whole, isComplete: true), Drawing(whole))
            XCTAssertEqual(reader.drawing(of: "Another one", isComplete: true), Drawing("Another one"))
        }
    }

    func testLinesInPieces() {
        var lines = LineBuffer()
        XCTAssertEqual(lines.add(Data("on".utf8)), [])
        XCTAssertEqual(lines.add(Data("e\ntwo\n\nthr".utf8)), [Data("one".utf8), Data("two".utf8), Data()])
        XCTAssertEqual(lines.add(Data("ee".utf8)), [])
        XCTAssertEqual(lines.add(Data("\n".utf8)), [Data("three".utf8)])
        XCTAssertEqual(lines.add(Data("\n".utf8)), [Data()])
    }

    @MainActor func testTextWithoutLetters() async {
        XCTAssertTrue(MessageFlow.holds("Hello, there", "hello there"))
        XCTAssertTrue(MessageFlow.holds(" 👍 ", "👍"))
        XCTAssertFalse(MessageFlow.holds("", "👍"))
        XCTAssertFalse(MessageFlow.holds("Reply to Rowan", "?"))
    }
}
