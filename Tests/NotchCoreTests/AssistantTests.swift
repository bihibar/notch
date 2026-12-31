import XCTest
@testable import NotchCore

final class AssistantTests: XCTestCase {
    private let utc = TimeZone(identifier: "UTC")!

    func testReadsStream() {
        func event(_ text: String) -> Assistant.Event? { Assistant.event(from: Data(text.utf8)) }
        XCTAssertEqual(event(#"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"Hi"}}}"#), .text("Hi"))
        XCTAssertEqual(event(#"{"type":"stream_event","event":{"type":"content_block_start","content_block":{"type":"tool_use","name":"WebSearch"}}}"#), .tool("WebSearch"))
        XCTAssertEqual(event(#"{"type":"result","is_error":false,"result":"Hi"}"#), .finished(error: nil))
        XCTAssertEqual(event(#"{"type":"result","is_error":true,"result":"Please run /login"}"#), .finished(error: "Please run /login"))
        XCTAssertNil(event(#"{"type":"system"}"#))
        XCTAssertNil(event("garbage"))
        XCTAssertEqual(Assistant.status(forTool: "mcp__notch__set_timer"), "Setting a timer")
    }

    func testMessageCarriesTime() throws {
        let line = try Assistant.message("hey\nthere", now: Date(timeIntervalSince1970: 0), timeZone: utc)
        XCTAssertEqual(line.filter { $0 == 0x0A }.count, 1, "one line, however many the user typed")
        let object = try JSONSerialization.jsonObject(with: line) as! [String: Any]
        XCTAssertEqual((object["message"] as! [String: Any])["content"] as? String, "[Thursday 1970-01-01T00:00 GMT] hey\nthere")
        let seen = try Assistant.message("hi", screen: "in front: Helium", now: Date(timeIntervalSince1970: 0), timeZone: utc)
        XCTAssertTrue(String(decoding: seen, as: UTF8.self).contains("[Thursday 1970-01-01T00:00 GMT; in front: Helium] hi"))
    }

    func testSentences() {
        var chunker = SentenceChunker()
        XCTAssertEqual(chunker.add("It's 3."), [])
        XCTAssertEqual(chunker.add("5 miles. That is **far"), ["It's 3.5 miles."])
        XCTAssertEqual(chunker.add("**!\nOk"), ["That is far!"])
        XCTAssertEqual(chunker.finish(), "Ok")
        XCTAssertNil(chunker.finish())
    }

    func testCountdownText() {
        let now = Date(timeIntervalSince1970: 0)
        XCTAssertEqual(Countdown(label: "", end: now.addingTimeInterval(61.2)).remaining(at: now), "1:02")
        XCTAssertEqual(Countdown(label: "", end: now.addingTimeInterval(3661)).remaining(at: now), "1:01:01")
        XCTAssertEqual(Countdown(label: "", end: now).remaining(at: now.addingTimeInterval(5)), "0:00")
    }

    func testToolInput() throws {
        let json = #"{"a":5,"b":"7","c":"  ","d":"1970-01-02T00:00:00","e":1e300}"#
        let input = ToolInput(try JSONSerialization.jsonObject(with: Data(json.utf8)) as! [String: Any])
        XCTAssertEqual(input.integer("a"), 5)
        XCTAssertEqual(input.integer("b"), 7)
        XCTAssertNil(input.string("c"))
        XCTAssertEqual(input.date("d", timeZone: utc), Date(timeIntervalSince1970: 86400))
        XCTAssertNil(input.integer("e"))
        XCTAssertNil(input.date("a"))
    }

    func testServesTools() async throws {
        let server = ToolServer { tool, input in
            guard let name = input.string("name") else { throw ToolError("Need a name.") }
            return ToolReply("\(tool): \(name)", jpeg: tool == "see_screen" ? Data([1]) : nil)
        }
        func call(_ text: String) async throws -> [String: Any]? {
            guard let data = await server.reply(to: Data(text.utf8)) else { return nil }
            return try JSONSerialization.jsonObject(with: data) as? [String: Any]
        }
        let list = try await call(#"{"jsonrpc":"2.0","id":1,"method":"tools/list"}"#)
        XCTAssertEqual(((list?["result"] as? [String: Any])?["tools"] as? [Any])?.count, AssistantTool.all.count)

        let good = try await call(#"{"id":2,"method":"tools/call","params":{"name":"open_app","arguments":{"name":"Safari"}}}"#)?["result"] as? [String: Any]
        XCTAssertEqual((good?["content"] as? [[String: Any]])?.first?["text"] as? String, "open_app: Safari")
        XCTAssertEqual(good?["isError"] as? Bool, false)

        for bad in [#"{"id":3,"method":"tools/call","params":{"name":"open_app"}}"#, #"{"id":4,"method":"tools/call","params":{"name":"rm"}}"#] {
            let result = try await call(bad)?["result"] as? [String: Any]
            XCTAssertEqual(result?["isError"] as? Bool, true)
        }
        let note = try await call(#"{"method":"notifications/initialized"}"#)
        XCTAssertNil(note)
        let unknown = try await call(#"{"id":5,"method":"nope"}"#)
        XCTAssertNotNil(unknown?["error"])
    }

    func testLines() {
        var buffer = LineBuffer()
        XCTAssertEqual(buffer.add(Data("a\nb".utf8)), [Data("a".utf8)])
        XCTAssertEqual(buffer.add(Data("c\n\n".utf8)), [Data("bc".utf8), Data()])
    }
}
