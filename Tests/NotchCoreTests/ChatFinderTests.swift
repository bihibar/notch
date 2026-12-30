import XCTest
@testable import NotchCore

final class ChatFinderTests: XCTestCase {
    /// X's messages page: navigation, the list of chats, and the open chat.
    private func page(header: String?, chats: [String], extra: [ChatFinder.Spot] = []) -> [ChatFinder.Spot] {
        var spots = [ChatFinder.Spot("Address and search bar", CGRect(x: 200, y: 40, width: 600, height: 30), isField: true, number: 1),
                     .init("Post", CGRect(x: 10, y: 500, width: 80, height: 40), number: 2)]
        for (i, chat) in chats.enumerated() {
            let y = 160 + CGFloat(i) * 70
            spots.append(.init("\(chat) 2w see you", CGRect(x: 100, y: y, width: 300, height: 64), number: 10 + i))
            spots.append(.init(chat, CGRect(x: 150, y: y + 8, width: 90, height: 18), number: 30 + i))
        }
        if let header {
            spots += [.init(header, CGRect(x: 480, y: 100, width: 120, height: 22)), .init("ask jonathan about it", CGRect(x: 480, y: 500, width: 200, height: 30)),
                      .init("Message", CGRect(x: 430, y: 900, width: 600, height: 44), isField: true, number: 50)]
        }
        return spots + extra
    }

    func testOpenChat() {
        for name in ["jonathan", "jonaathan", "Jonathan"] {
            XCTAssertEqual(ChatFinder.find(name, in: page(header: "jonathan", chats: ["jonathan", "Sam"])), .open(field: 50, name: "jonathan"), name)
        }
    }

    func testOtherChatOpen() {
        XCTAssertEqual(ChatFinder.find("jonathan", in: page(header: "Sam Lee", chats: ["Sam Lee", "jonathan"])), .listed(number: 11, name: "jonathan 2w see you"))
        XCTAssertEqual(ChatFinder.find("jonathan", in: page(header: "Sam Lee", chats: ["Sam Lee"])), .none, "a mention in a message isn't their chat")
        XCTAssertEqual(ChatFinder.find("jonathan", in: page(header: nil, chats: ["jonathan"])), .listed(number: 10, name: "jonathan 2w see you"))
    }

    func testUnclear() {
        guard case .several = ChatFinder.find("sam", in: page(header: nil, chats: ["Sam Lee", "Sam Rai"])) else { return XCTFail() }
        guard case .several = ChatFinder.find("sam", in: page(header: "Sam, Rowan", chats: [])) else { return XCTFail("a group") }
        XCTAssertEqual(ChatFinder.find("sam", in: page(header: nil, chats: ["Pam Lee"])), .none, "short names must match exactly")
    }

    func testNeverAPostBox() {
        let box = ChatFinder.Spot("Post text What's happening?", CGRect(x: 430, y: 950, width: 600, height: 44), isField: true, number: 60)
        XCTAssertEqual(ChatFinder.find("jonathan", in: page(header: "jonathan", chats: [], extra: [box])), .open(field: 50, name: "jonathan"))
        for label in ["Post your reply", "Add a comment", "Search messages", "Address and search bar", "What’s happening?"] { XCTAssertFalse(ChatFinder.isMessageField(label), label) }
        for label in ["Message", "Start a new message", "Type a message", "Message Sam", "iMessage"] { XCTAssertTrue(ChatFinder.isMessageField(label), label) }
    }

    func testFindsTheSendButton() {
        let field = CGRect(x: 300, y: 500, width: 400, height: 40)
        let plus = (label: "", frame: CGRect(x: 260, y: 502, width: 36, height: 36)), arrow = (label: "", frame: CGRect(x: 705, y: 502, width: 36, height: 36))
        let emoji = (label: "Emoji", frame: CGRect(x: 640, y: 502, width: 36, height: 36)), above = (label: "", frame: CGRect(x: 705, y: 300, width: 36, height: 36))
        XCTAssertEqual(ChatFinder.sendButton(in: [plus, emoji, arrow, above], beside: field), 2)
        XCTAssertEqual(ChatFinder.sendButton(in: [arrow, (label: "Send message", frame: emoji.frame)], beside: field), 1)
        XCTAssertNil(ChatFinder.sendButton(in: [plus, emoji, above, (label: "Voice message", frame: arrow.frame)], beside: field))
        XCTAssertNil(ChatFinder.sendButton(in: [(label: "Send money", frame: arrow.frame)], beside: field))
    }

    func testAFieldWithoutANameCountsOnlyAtTheBottom() {
        let header = ChatFinder.Spot("Rowan Rai", CGRect(x: 320, y: 20, width: 90, height: 20))
        let bottom = ChatFinder.Spot("", CGRect(x: 300, y: 560, width: 400, height: 40), isField: true, number: 1)
        XCTAssertEqual(ChatFinder.find("rowan", in: [header, bottom]), .open(field: 1, name: "Rowan Rai"))
        let middle = ChatFinder.Spot("", CGRect(x: 300, y: 200, width: 400, height: 40), isField: true, number: 1)
        XCTAssertEqual(ChatFinder.find("rowan", in: [header, middle, .init("last line", CGRect(x: 300, y: 580, width: 90, height: 20))]), .none)
    }
}
