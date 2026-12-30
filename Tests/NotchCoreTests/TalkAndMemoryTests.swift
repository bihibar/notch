import XCTest
@testable import NotchCore

final class TalkAndMemoryTests: XCTestCase {
    func testEchoIsNotTheUser() {
        let reply = "Conductor is open and switched to the Send flow workspace."
        XCTAssertEqual(LiveTalk.removingEcho("conductor is open and switched to the", of: reply), "")
        XCTAssertEqual(LiveTalk.removingEcho("Conductor is open and switched to the sand flow", of: reply), "")
        XCTAssertEqual(LiveTalk.removingEcho("is open and switched stop", of: reply), "stop")
        XCTAssertEqual(LiveTalk.removingEcho("no wait open slack instead", of: reply), "no wait open slack instead")
        XCTAssertEqual(LiveTalk.removingEcho("what's next", of: ""), "what's next")
    }

    func testPauses() {
        XCTAssertLessThan(LiveTalk.pause(after: "open Slack"), 0.4)
        XCTAssertLessThan(LiveTalk.pause(after: "Stop."), 0.4)
        XCTAssertGreaterThan(LiveTalk.pause(after: "text Rowan saying"), 1)
        XCTAssertGreaterThan(LiveTalk.pause(after: "Open Slack and"), 1)
        XCTAssertLessThan(LiveTalk.pause(after: "What's on my calendar?"), LiveTalk.pause(after: "what's on my calendar"))
    }

    func testAnswers() {
        XCTAssertEqual(LiveTalk.answer("Yes, send it."), true)
        XCTAssertEqual(LiveTalk.answer("Don’t send it"), false)
        XCTAssertNil(LiveTalk.answer("yes but change the last line"))
        XCTAssertNil(LiveTalk.answer("Say yes or no"))
        XCTAssertTrue(LiveTalk.isGoodbye("Okay, bye!"))
        XCTAssertFalse(LiveTalk.isGoodbye("tell Rowan bye"))
        for done in ["Close.", "Okay, now you can close.", "you can close now", "Close it, thanks", "Okay I'm done", "go back"] { XCTAssertTrue(LiveTalk.isGoodbye(done), done) }
        for more in ["close the app", "close Slack", "close the window", "can you", "okay", "how close is it"] { XCTAssertFalse(LiveTalk.isGoodbye(more), more) }
        XCTAssertEqual(QuickCommand.parse("okay now you can close the app"), .init("close_app"))
        XCTAssertEqual(QuickCommand.parse("Can you close the app?"), .init("close_app"))
        XCTAssertEqual(QuickCommand.parse("close Slack please"), .init("close_app", ["name": "Slack"]))
        for other in ["close the tab", "close this window", "close it", "quit my job"] { XCTAssertNil(QuickCommand.parse(other), other) }
        XCTAssertFalse(LiveTalk.isStop("stop the music"))
    }

    func testMemory() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let memory = Memory(directory: folder)
        XCTAssertEqual(memory.summary(), "")
        XCTAssertEqual(try memory.remember("Rowan is the\ndesigner"), "Remembered.")
        XCTAssertEqual(try memory.remember("rowan is the designer"), "Already remembered.")
        try memory.remember("Prefers short replies")
        XCTAssertEqual(memory.summary(), "- Rowan is the designer\n- Prefers short replies")
        XCTAssertEqual(memory.summary(limit: 30), "- Prefers short replies", "the newest stay")
        XCTAssertThrowsError(try memory.remember("my password is hunter2"))
        XCTAssertThrowsError(try memory.forget("nothing like this"))
        _ = try memory.forget("rowan designer")
        XCTAssertEqual(memory.facts(), ["Prefers short replies"])

        _ = try memory.note("Buy milk", title: "../../Shopping")
        _ = try memory.note("Eggs", title: "shopping")
        XCTAssertEqual(memory.noteNames(), ["Shopping"])
        XCTAssertTrue(memory.findNotes("eggs").contains("Buy milk"))
        XCTAssertEqual(QuickCommand.parse("remember that Rowan likes tea"), .init("remember", ["fact": "Rowan likes tea"]))
        XCTAssertNil(QuickCommand.parse("remember this"))
        XCTAssertEqual(QuickCommand.parse("take a note: call the bank")?.values["text"], "call the bank")
    }

    func testPageText() {
        XCTAssertEqual(PageText.plain("<head><title>x</title></head><h1>Hi&nbsp;there</h1><script>var a</script><p>One <b>two</b></p>"), "Hi there\nOne two")
    }
}
