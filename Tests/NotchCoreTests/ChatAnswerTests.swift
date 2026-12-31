import XCTest
@testable import NotchCore

final class ChatAnswerTests: XCTestCase {
    func testFindsCodexsLastAnswer() {
        let log = [
            #"{"type":"response_item","payload":{"type":"message","role":"assistant","content":[{"type":"output_text","text":"Looking."}]}}"#,
            #"{"type":"response_item","payload":{"type":"message","role":"assistant","content":[{"type":"output_text","text":"All 12 tests pass."}]}}"#,
            #"{"type":"response_item","payload":{"type":"message","role":"user","content":[{"type":"input_text","text":"Ask the assistant"}]}}"#,
            #"{"type":"event_msg","payload":{"type":"token_count"}}"#,
        ].joined(separator: "\n")
        XCTAssertEqual(ChatLog.lastCodexMessage(in: Data(log.utf8)), "All 12 tests pass.")
        XCTAssertEqual(ChatLog.lastCodexMessage(in: Data(#"{"payload":{"type":"task_complete","last_agent_message":"Done."}}"#.utf8)), "Done.")
        XCTAssertNil(ChatLog.lastCodexMessage(in: Data("half a line".utf8)))
    }

    func testLeavesOutSubagents() {
        let log = [
            #"{"type":"assistant","parent_tool_use_id":null,"message":{"content":[{"type":"text","text":"The main one"}]}}"#,
            #"{"type":"assistant","parent_tool_use_id":"tool_1","message":{"content":[{"type":"text","text":"A helper"}]}}"#,
        ].joined(separator: "\n")
        XCTAssertEqual(ChatLog.lastMessage(in: Data(log.utf8)), "The main one")
    }

    func testReadsWellInASmallPanel() {
        let text = "## What **changed**\n\n\n- One\n  - Two\n---\n| File | Lines |\n|---|---:|\n| a.swift | 12 |\n```swift\n# not a title\n```\nDone."
        XCTAssertEqual(ChatLog.brief(text).text, "**What changed**\n\n• One\n  • Two\nFile · Lines\na.swift · 12\n# not a title\nDone.")
        XCTAssertFalse(ChatLog.brief(text).isCut)
    }

    func testCutsWhereSomethingEnds() {
        let long = ChatLog.brief(String(repeating: "This is a sentence. ", count: 200), limit: 300)
        XCTAssertTrue(long.isCut)
        XCTAssertTrue(long.text.hasSuffix("sentence."))
        XCTAssertLessThanOrEqual(long.text.count, 300)
        let endless = ChatLog.brief(String(repeating: "a", count: 900), limit: 300)
        XCTAssertEqual(endless.text.count, 300)
    }
}
