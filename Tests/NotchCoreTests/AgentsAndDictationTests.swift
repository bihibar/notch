import XCTest
@testable import NotchCore

final class AgentsAndDictationTests: XCTestCase {
    func testHoldingTheKey() {
        var key = TalkKey()
        XCTAssertEqual(key.press(at: 0), .start)
        XCTAssertEqual(key.release(at: 2), .finish)
        XCTAssertNil(key.settle(at: 3))
    }

    func testPressingTwiceKeepsGoing() {
        var key = TalkKey()
        XCTAssertEqual(key.press(at: 0), .start)
        XCTAssertNil(key.release(at: 0.1))
        XCTAssertNil(key.press(at: 0.3))
        XCTAssertTrue(key.isLocked)
        XCTAssertNil(key.release(at: 0.4))
        XCTAssertNil(key.settle(at: 0.5))
        XCTAssertEqual(key.press(at: 20), .finish)
        XCTAssertNil(key.release(at: 20.1))
        XCTAssertEqual(key.press(at: 21), .start)
    }

    func testATapOrAShortcutIsNotDictation() {
        var key = TalkKey()
        XCTAssertEqual(key.press(at: 0), .start)
        XCTAssertNil(key.release(at: 0.1))
        XCTAssertNil(key.settle(at: 0.2))
        XCTAssertEqual(key.settle(at: 0.5), .cancel)
        XCTAssertEqual(key.press(at: 1), .start)
        XCTAssertEqual(key.otherKey(), .cancel)
        XCTAssertNil(key.release(at: 3))
        XCTAssertEqual(key.press(at: 4), .start)
    }

    func testCodexLog() {
        let start = CodexLog.start(Data(#"{"type":"session_meta","payload":{"id":"a","cwd":"/w/harbor","source":"cli","thread_source":"user"}}"#.utf8))
        XCTAssertEqual(start, .init(id: "a", cwd: "/w/harbor", isSubagent: false))
        XCTAssertEqual(CodexLog.start(Data(#"{"type":"session_meta","payload":{"id":"a","source":{"subagent":{}}}}"#.utf8))?.isSubagent, true)
        func line(_ type: String) -> String { #"{"timestamp":"2026-12-31T01:02:03.456Z","type":"event_msg","payload":{"type":"\#(type)"}}"# + "\n" }
        let chat = #"{"type":"response_item","payload":{"text":"task_complete"}}"# + "\n"
        XCTAssertEqual(CodexLog.state(Data((line("task_started") + chat).utf8))?.state, .working)
        XCTAssertEqual(CodexLog.state(Data((line("task_started") + line("task_complete")).utf8))?.state, .done)
        XCTAssertEqual(CodexLog.state(Data(line("turn_aborted").utf8))?.state, .idle)
        XCTAssertNil(CodexLog.state(Data(chat.utf8)))
    }

    func testOtherAppsStates() {
        XCTAssertEqual(T3Code.state(run: "running", requests: 0), .working)
        XCTAssertEqual(T3Code.state(run: "running", requests: 1), .needsYou)
        XCTAssertEqual(T3Code.state(run: "completed", requests: 0), .done)
        XCTAssertNil(T3Code.state(run: "rolled_back", requests: 0))
        XCTAssertEqual(OpenCode.state(busy: 2000, idle: 1000, outcome: "succeeded")?.state, .working)
        XCTAssertEqual(OpenCode.state(busy: 1000, idle: 2000, outcome: "succeeded")?.state, .done)
        XCTAssertNil(OpenCode.state(busy: nil, idle: nil, outcome: nil))
    }

    func testAnyAgentIsKnownByItsProgram() {
        XCTAssertEqual(AgentProgram.name(process: "opencode"), "OpenCode")
        XCTAssertEqual(AgentProgram.name(process: "node", arguments: ["node", "--no-warnings", "/opt/homebrew/bin/gemini"]), "Gemini CLI")
        XCTAssertEqual(AgentProgram.name(process: "node", arguments: ["node", "/x/node_modules/@google/gemini-cli/dist/index.js"]), "Gemini CLI")
        XCTAssertEqual(AgentProgram.name(process: "python3.12", arguments: ["python", "/x/bin/aider", "--model", "x"]), "Aider")
        XCTAssertNil(AgentProgram.name(process: "node", arguments: ["node", "server.js", "codex"]))
        XCTAssertNil(AgentProgram.name(process: "vim", arguments: ["vim", "claude"]))
        XCTAssertTrue(AgentProgram.isInEditor(["gemini", "--experimental-acp"]))
    }

    func testLabels() {
        let t3 = AgentPlace(bundle: "com.t3tools.t3code", name: "T3 Code (Beta)", path: nil), terminal = AgentPlace(bundle: "com.mitchellh.ghostty", name: "Ghostty", path: nil)
        XCTAssertEqual(AgentSession(id: "a", cwd: "/w", since: Date(), place: t3).label, "T3 Code")
        XCTAssertEqual(AgentSession(id: "a", cwd: "/w", since: Date(), place: terminal).label, "Claude Code in Ghostty")
        XCTAssertEqual(AgentSession(id: "a", cwd: "/w", since: Date(), agent: "Codex", place: terminal).label, "Codex in Ghostty")
        XCTAssertEqual(AgentSession(id: "a", cwd: "/w", since: Date(), agent: "Codex").label, "Codex")
    }

    func testCodexTalk() {
        XCTAssertEqual(CodexTalk.servers(in: "[mcp_servers.one]\nurl=1\n[mcp_servers.one.env]\n[mcp_servers.\"two words\"]\n[other]"), ["one", "\"two words\""])
        func news(_ line: String) -> CodexTalk.News? { CodexTalk.news(from: Data(line.utf8)) }
        XCTAssertEqual(news(#"{"id":2,"result":{"data":[{"id":"a"},{"id":"b","isDefault":true}]}}"#), .model("b"))
        XCTAssertEqual(news(#"{"id":3,"result":{"thread":{"id":"t"}}}"#), .thread("t"))
        XCTAssertEqual(news(#"{"method":"item/agentMessage/delta","params":{"delta":"Hi"}}"#), .event(.text("Hi")))
        XCTAssertEqual(news(#"{"method":"item/started","params":{"item":{"type":"mcpToolCall","tool":"set_timer"}}}"#), .event(.tool("mcp__notch__set_timer")))
        XCTAssertEqual(news(#"{"method":"turn/completed","params":{"turn":{"status":"completed"}}}"#), .event(.finished(error: nil)))
        XCTAssertEqual(news(#"{"method":"turn/completed","params":{"turn":{"status":"failed","error":{"message":"{\"error\":{\"message\":\"No model\"}}"}}}}"#), .event(.finished(error: "No model")))
        XCTAssertEqual(news(#"{"id":0,"method":"item/tool/requestUserInput","params":{}}"#), .asks(0))
        XCTAssertNil(news("not json"))
        // Without tools there's no server and no search.
        XCTAssertFalse(CodexTalk.arguments(socket: nil, servers: []).contains { $0.contains("notch") || $0.contains("live") })
    }

    func testDictatedText() {
        XCTAssertEqual(DictatedText.clean("  One  two \n"), "One two")
        XCTAssertEqual(DictatedText.joined("More", after: "."), " More")
        XCTAssertEqual(DictatedText.joined("More", after: " "), "More")
        XCTAssertEqual(DictatedText.joined("More", after: "("), "More")
        XCTAssertEqual(DictatedText.joined("More", after: nil), "More")
    }

    func testKeyHasToComeUpAfterEscape() {
        var key = TalkKey()
        XCTAssertEqual(key.press(at: 0), .start)
        key.reset(unlessDown: true)
        XCTAssertNil(key.release(at: 2))
        XCTAssertEqual(key.press(at: 3), .start)
    }
}
