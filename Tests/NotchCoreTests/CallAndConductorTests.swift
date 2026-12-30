import XCTest
@testable import NotchCore

final class CallAndConductorTests: XCTestCase {
    private let t = Date(timeIntervalSince1970: 1_000_000)
    private func at(_ seconds: Double) -> Date { t.addingTimeInterval(seconds) }

    func testDetectsACall() {
        var detector = CallDetector()
        let call = [AudioUse(app: "zoom", input: true, output: true)]
        XCTAssertNil(detector.update([AudioUse(app: "music", input: false, output: true)], now: t))
        XCTAssertFalse(detector.isWaiting)
        XCTAssertNil(detector.update(call, now: t))
        XCTAssertTrue(detector.isWaiting)
        XCTAssertEqual(detector.update(call, now: at(4)), .started(app: "zoom"))
        XCTAssertFalse(detector.isWaiting)
        // A short gap isn't the end.
        XCTAssertNil(detector.update([], now: at(10)))
        XCTAssertNil(detector.update(call, now: at(12)))
        XCTAssertNil(detector.update([], now: at(20)))
        XCTAssertEqual(detector.update([], now: at(26)), .ended(app: "zoom"))
        XCTAssertNil(detector.app)
    }

    func testBriefUseIsNotACall() {
        var detector = CallDetector()
        let use = [AudioUse(app: "chat", input: true, output: true)]
        XCTAssertNil(detector.update(use, now: t))
        XCTAssertNil(detector.update([], now: at(2)))
        XCTAssertNil(detector.update(use, now: at(5)))
        XCTAssertNil(detector.app)
    }

    func testMutingKeepsTheCall() {
        var detector = CallDetector()
        let call = [AudioUse(app: "meet", input: true, output: true)], muted = [AudioUse(app: "meet", input: false, output: true)]
        _ = detector.update(call, now: t)
        _ = detector.update(call, now: at(5))
        XCTAssertNil(detector.update(muted, now: at(10)))
        XCTAssertNil(detector.update(muted, now: at(60)))
        XCTAssertEqual(detector.update(muted, now: at(100)), .ended(app: "meet"))
    }

    func testOwners() {
        XCTAssertEqual(CallApp.owner(of: "com.hnc.Discord.helper.Renderer"), "com.hnc.Discord")
        XCTAssertEqual(CallApp.owner(of: "com.google.Chrome.helper"), "com.google.Chrome")
        XCTAssertEqual(CallApp.owner(of: "us.zoom.xos"), "us.zoom.xos")
        XCTAssertEqual(CallApp.owner(of: "com.apple.avconferenced"), "com.apple.FaceTime")
        XCTAssertNil(CallApp.owner(of: "com.granola.app.helper"))
        XCTAssertNil(CallApp.owner(of: "com.bihibar.notch"))
        XCTAssertNil(CallApp.owner(of: ""))
    }

    func testTranscript() {
        var transcript = CallTranscript(app: "Zoom", start: t)
        func add(_ isUser: Bool, _ text: String, _ start: Double, _ end: Double) {
            transcript.add(.init(isUser: isUser, text: text, start: at(start), end: at(end)))
        }
        add(true, "Hi, can you hear me?", 1, 3)
        XCTAssertFalse(transcript.isCall)
        add(false, "Yes. Let's ship the new wallet page on Friday.", 4, 8)
        add(true, "let's ship the new wallet page on friday", 4.5, 8.5) // the speakers, heard by the microphone
        add(true, "Friday works.", 12, 13)
        add(true, "I'll write it up.", 14, 15)
        add(false, " ", 16, 17)
        XCTAssertTrue(transcript.isCall)
        XCTAssertEqual(transcript.plainText, """
        [0:01] You: Hi, can you hear me?

        [0:04] Them: Yes. Let's ship the new wallet page on Friday.

        [0:12] You: Friday works. I'll write it up.
        """)
        let document = transcript.document(notes: "# Wallet launch\n\nShipping Friday.", date: "today")
        XCTAssertEqual(document.title, "Wallet launch")
        XCTAssertTrue(document.text.hasPrefix("# Wallet launch\n\nZoom, today\n\nShipping Friday.\n\n## Transcript"))
        XCTAssertEqual(transcript.document(notes: nil, date: "today").title, "Zoom call")
        XCTAssertEqual(CallTranscript.fileName(title: "a/b: c", date: "D"), "D a-b- c.md")
    }

    func testConductorLinks() {
        XCTAssertEqual(Conductor.link(workspace: "a-1", session: "b")?.absoluteString, "conductor://workspace?id=a-1&session=b")
        XCTAssertEqual(Conductor.link(newTask: "Fix login & logout", repoPath: "/x/my app")?.absoluteString,
                       "conductor://prompt=Fix%20login%20%26%20logout&path=%2Fx%2Fmy%20app")
        XCTAssertEqual(Conductor.link(newTask: nil, repoPath: "/x")?.absoluteString, "conductor://path=%2Fx")
    }

    func testConductorWorkspaces() {
        func item(_ id: String, _ name: String, _ repo: String, _ time: Double) -> ConductorWorkspace {
            .init(id: id, name: name, repo: repo, repoPath: "/r", path: "/w/\(id)", lastActivity: at(time))
        }
        let all = [item("1", "Fix header", "landing-page", 1), item("2", "Send flow", "example-wallet", 3), item("3", "Icons", "landing-page", 2)]
        let groups = Conductor.grouped(all)
        XCTAssertEqual(groups.map(\.repo), ["example-wallet", "landing-page"])
        XCTAssertEqual(groups[1].workspaces.map(\.id), ["3", "1"])
        XCTAssertEqual(Conductor.search("landing page icons", in: all).map(\.id), ["3"])
        XCTAssertEqual(Conductor.search("", in: all).count, 3)
        XCTAssertEqual(Conductor.state("needs_user_input").state, .needsYou)
        XCTAssertEqual(Conductor.state("idle").state, .idle)
    }

    func testDictatedMessage() throws {
        let line = try Assistant.message("hello", isDictated: true)
        XCTAssertTrue(String(decoding: line, as: UTF8.self).contains("(dictated) hello"))
    }

    func testImages() async throws {
        let line = try Assistant.message("what is this", images: [Data([1, 2])])
        let message = (try JSONSerialization.jsonObject(with: line) as? [String: Any])?["message"] as? [String: Any]
        XCTAssertEqual((message?["content"] as? [[String: Any]])?.map { $0["type"] as? String }, ["image", "text"])

        let server = ToolServer { _, _ in ToolReply("Here", jpeg: Data([1, 2])) }
        let data = await server.reply(to: Data(#"{"id":1,"method":"tools/call","params":{"name":"see_screen"}}"#.utf8))
        let reply = try JSONSerialization.jsonObject(with: XCTUnwrap(data)) as? [String: Any]
        let content = (reply?["result"] as? [String: Any])?["content"] as? [[String: Any]]
        XCTAssertEqual(content?.last?["mimeType"] as? String, "image/jpeg")
    }

    func testSteps() throws {
        XCTAssertEqual(try AppStep.parse("key cmd+k\n type Rowan R\nwait 1\npress 12\nkey Return"),
                       [.key("k", modifiers: ["command"]), .type("Rowan R"), .wait(1), .press(12), .key("return", modifiers: [])])
        for bad in ["", "press x", "key cmd+banana", "key hyper+k", "run rm", "type", String(repeating: "wait 1\n", count: 13)] {
            XCTAssertThrowsError(try AppStep.parse(bad), bad)
        }
    }

    func testOnlyCriticalStepsNeedApproval() {
        func asks(_ key: String, _ role: String, _ label: String, _ modifiers: Set<String> = [], subrole: String = "", draft: String = "",
                  flagged: Bool = false) -> Bool {
            AppRules.needsApproval(key: key, modifiers: modifiers, role: role, subrole: subrole, label: label, draft: draft, isFlagged: flagged)
        }
        // Ordinary messages just go.
        XCTAssertFalse(asks("return", "AXTextArea", "Message to Rowan", draft: "this is a test"))
        XCTAssertFalse(asks("return", "AXTextArea", "Message", draft: "please delete the old build"))
        XCTAssertFalse(AppRules.needsApproval(pressing: "Send now", draft: "see you at 5"))
        XCTAssertFalse(asks("return", "", " "))
        XCTAssertFalse(asks("return", "AXTextField", "Address and search bar", draft: "example.com"))
        XCTAssertFalse(asks("return", "AXComboBox", "Search", draft: "resignation letter"))
        XCTAssertFalse(asks("return", "AXTextField", "", subrole: "AXSearchField"))
        XCTAssertFalse(asks("delete", "AXTextArea", "Message"))
        // Critical ones are asked about, however they're sent.
        for draft in ["Hi, I’m resigning from my role", "I quit", "here is my two weeks' notice", "the password is hunter2"] {
            XCTAssertTrue(asks("return", "AXTextArea", "Message", draft: draft), draft)
            XCTAssertTrue(asks("return", "AXTextArea", "Message", ["command"], draft: draft), draft)
            XCTAssertTrue(asks("space", "AXButton", "Send", draft: draft), draft)
            XCTAssertTrue(AppRules.needsApproval(pressing: "Send now", draft: draft), draft)
        }
        XCTAssertTrue(asks("return", "AXTextArea", "Message", draft: "hello", flagged: true))
        XCTAssertTrue(asks("return", "AXWindow", " Delete"))
        XCTAssertTrue(asks("delete", "AXTextArea", "Message", ["command"]))
        XCTAssertTrue(asks("delete", "AXRow", "Invoice"))
        XCTAssertTrue(asks("return", "AXTextField", "Address and search bar", draft: "example.com/?q=private"))
        for label in ["Delete message…", "Place order", "Pay now", "Leave channel", "Move to Trash"] {
            XCTAssertTrue(AppRules.needsApproval(pressing: label), label)
        }
        XCTAssertFalse(AppRules.needsApproval(pressing: "Rowan, direct message"))
        XCTAssertTrue(AppRules.isOffLimits("com.apple.Terminal"))
        XCTAssertTrue(AppRules.isOffLimits("com.apple.systempreferences"))
        XCTAssertFalse(AppRules.isOffLimits("com.tinyspeck.slackmacgap"))
    }
}
