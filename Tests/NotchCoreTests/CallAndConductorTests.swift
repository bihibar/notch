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

    func testAloneInAMeeting() {
        var detector = CallDetector()
        let alone = [AudioUse(app: "browser", input: true, output: false, isMeeting: true)], muted = [AudioUse(app: "browser", input: false, output: false, isMeeting: true)]
        // Its window may say so a moment later than its sound.
        XCTAssertNil(detector.update([AudioUse(app: "browser", input: true, output: false)], now: t))
        XCTAssertTrue(detector.isWaiting)
        // A meeting counts right away, so its first words aren't missed.
        XCTAssertEqual(detector.update(alone, now: at(2)), .started(app: "browser"))
        XCTAssertNil(detector.update(muted, now: at(10)))
        XCTAssertNil(detector.update(muted, now: at(20)))
        XCTAssertNil(detector.update(alone, now: at(25)))
        XCTAssertNil(detector.update([], now: at(30)))
        XCTAssertEqual(detector.update([], now: at(37)), .ended(app: "browser"))
        // Dictating into a web page isn't a call, and isn't watched for long.
        let dictation = [AudioUse(app: "browser", input: true, output: false)]
        XCTAssertNil(detector.update(dictation, now: at(100)))
        XCTAssertNil(detector.update(dictation, now: at(130)))
        XCTAssertFalse(detector.isWaiting)
    }

    func testReadingNotesBack() {
        var call = CallTranscript(app: "Zoom", start: t)
        call.add(.init(speaker: nil, text: "At 10:30: yes.", start: t, end: at(2)))
        call.add(.init(speaker: "Ana", text: "Good.", start: at(65), end: at(66)))
        let document = CallDocument(call.document(notes: "Launch date\nIt was **decided**.\n\n## Next steps\n\n- Ana: ship", date: "today").text)
        XCTAssertEqual(document.title, "Launch date")
        XCTAssertEqual(document.blocks, [.text("Zoom, today"), .text("It was **decided**."), .heading("Next steps"), .bullet("Ana: ship"), .heading("Transcript"),
                                         .line(time: "0:00", speaker: nil, text: "At 10:30: yes."), .line(time: "1:05", speaker: "Ana", text: "Good.")])
    }

    func testLongCallIsReadInPartsAtOnceAndKeptInOrder() async {
        actor Count { var now = 0, most = 0; func start() { now += 1; most = max(most, now) }; func end() { now -= 1 } }
        let count = Count(), jobs = ["paint the fence", "order new chairs", "call the plumber", "translate our brochure", "repair that scanner", "book train tickets", "water every plant", "archive old invoices", "bake lemon cake", "rent a projector"]
        func job(_ line: Int) -> String { jobs[(line - 1) / 100] }
        let lines = (1...1000).map { CallTranscript.Line(speaker: "Ana", text: "I will \(job($0)) as soon as there is a quiet moment for it, most likely on one of the next few days.", start: Date(timeIntervalSince1970: Double($0)), end: Date(timeIntervalSince1970: Double($0) + 1)) }
        let notes = await CallNotes(isSmall: false) { prompt, text in
            guard prompt == CallNotes.factsPrompt else { return "Chores\n\nThere is a lot to do." }
            let first = CallNotes.numbers(String(text.prefix(12))).first ?? 1
            await count.start()
            // The first part is answered last.
            try? await Task.sleep(for: .milliseconds(first == 1 ? 120 : 30))
            await count.end()
            return "TASK [\(first)] Ana: \(job(first))"
        }.write(from: lines) ?? ""
        let most = await count.most
        XCTAssertGreaterThan(most, 1)
        XCTAssertLessThanOrEqual(most, 3)
        let order = jobs.compactMap { notes.lowercased().range(of: $0)?.lowerBound }
        XCTAssertGreaterThan(order.count, 2)
        XCTAssertEqual(order, order.sorted())
    }

    func testWhoIsSpeaking() {
        var levels = CallLevels(), time = 0.0
        /// Ten times a second for a while. The last answer counts.
        func hear(mine: Float, theirs: Float, _ seconds: Double) -> CallLevels.Voice {
            var voice = CallLevels.Voice.quiet
            for _ in 0..<Int(seconds * 10) {
                time += 0.1
                _ = levels.add(power: theirs, seconds: 0.1, isUser: false, at: time)
                voice = levels.add(power: mine, seconds: 0.1, isUser: true, at: time)
            }
            return voice
        }
        XCTAssertEqual(hear(mine: 0.002, theirs: 0, 3), .quiet)
        let me = hear(mine: 0.08, theirs: 0, 2)
        XCTAssertTrue(me.isUser)
        XCTAssertGreaterThan(me.level, 0.5)
        XCTAssertEqual(hear(mine: 0.002, theirs: 0, 0.5), .quiet)
        // Through the speakers, into the microphone.
        let them = hear(mine: 0.02, theirs: 0.08, 2)
        XCTAssertFalse(them.isUser)
        XCTAssertGreaterThan(them.level, 0.5)
        // A fan is loud at first, and then it's how the room sounds.
        XCTAssertEqual(hear(mine: 0.012, theirs: 0, 15), .quiet)
        XCTAssertTrue(hear(mine: 0.1, theirs: 0, 0.5).isUser)
    }

    func testLastThingAnAgentSaid() {
        func line(_ kind: String, _ content: String, side: Bool = false) -> String { #"{"type":"\#(kind)","isSidechain":\#(side),"message":{"content":\#(content)}}"# }
        let said = [#"half a line"}"#, line("assistant", #"[{"type":"text","text":"The page is live."}]"#), line("user", #""go on""#),
                    line("assistant", #"[{"type":"text","text":"From a subagent"}]"#, side: true), line("assistant", #"[{"type":"tool_use","name":"Bash","input":{}}]"#)]
        XCTAssertEqual(ChatLog.lastMessage(in: Data(said.joined(separator: "\n").utf8)), "The page is live.")
        let asked = said + [line("assistant", #"[{"type":"tool_use","name":"AskUserQuestion","input":{"questions":[{"question":"Delete the old one?","options":[{"label":"Yes"},{"label":"Keep it"}]}]}}]"#)]
        XCTAssertEqual(ChatLog.lastMessage(in: Data(asked.joined(separator: "\n").utf8)), "Delete the old one?\n• Yes\n• Keep it")
        XCTAssertNil(ChatLog.lastMessage(in: Data("nothing".utf8)))
    }

    func testFindingEveryonesPicture() {
        var pieces = [WindowPiece(parent: nil, size: CGSize(width: 1200, height: 800)), WindowPiece(parent: 0, classes: ["grid"], size: CGSize(width: 1200, height: 700))]
        for name in ["Ana Moreau", "Theo", "Sam Reed (You)"] {
            let tile = pieces.count
            pieces.append(WindowPiece(parent: 1, classes: ["xk2"], size: CGSize(width: 400, height: 300)))
            pieces.append(WindowPiece(parent: tile, classes: ["b7"], size: CGSize(width: 90, height: 20)))
            pieces.append(WindowPiece(parent: tile + 1, texts: [name], isText: true))
            pieces.append(WindowPiece(parent: tile, classes: ["material-icons"], size: CGSize(width: 20, height: 20)))
            pieces.append(WindowPiece(parent: tile + 3, texts: ["devices"], isText: true))
        }
        pieces.append(WindowPiece(parent: 0, texts: ["Meeting details"], isText: true))
        let tiles = CallTiles.find(in: pieces, user: "Sam Reed")
        XCTAssertEqual(tiles.map(\.name), ["Ana Moreau", "Theo", "Sam Reed"])
        XCTAssertEqual(tiles.map(\.isUser), [false, false, true])
        // A single thing with a word on it isn't a person.
        XCTAssertEqual(CallTiles.find(in: Array(pieces.prefix(7)), user: "Sam Reed"), [])
        XCTAssertTrue(CallTiles.isUser("Sam", "Sam Reed"))
        XCTAssertFalse(CallTiles.isUser("Sam Stone", "Sam Reed"))
    }

    func testLearningWhichMarkMeansTalking() {
        // Ana talks, then Theo, then the user, with silence between. "q1" is on whoever is quiet; "z" comes and goes by itself.
        var marks = TileMarks()
        let talk: [(String, ClosedRange<Double>)] = [("Ana", 2...9), ("Theo", 12...19), ("", 22...28), ("Ana", 31...36)]
        func words(_ names: Set<String>) -> [CallHearing.Word] { talk.filter { names.contains($0.0) }.flatMap { span in stride(from: span.1.lowerBound, to: span.1.upperBound, by: 0.5).map { .init("a", $0, $0 + 0.4) } } }
        for second in 0..<40 {
            let time = Double(second) + 0.4, now = talk.first { $0.1.contains(time - 0.4) }?.0
            var look: [String: Set<String>] = [:]
            for name in ["Ana", "Theo", ""] {
                look[name] = ["tile", name == now ? "q2" : "q1"]
                if second % 3 == 0, name == "Theo" { look[name]?.insert("z") }
            }
            marks.add(time: time, marks: look)
        }
        var names = SpeakerNames()
        names.marks = marks
        names.add(people: ["Ana", "Theo"])
        let known = names.learned(theirs: words(["Ana", "Theo"]), mine: words([""]))
        XCTAssertEqual(known.names(for: [.init("S1", 2, 9), .init("S2", 12, 19), .init("S1", 31, 36)]), ["S1": "Ana", "S2": "Theo"])
        // The window is covered for the rest of the call, and stays as it was.
        for second in 40..<140 { names.marks.add(time: Double(second), marks: ["Ana": ["tile", "q2"], "Theo": ["tile", "q1"], "": ["tile", "q1"]]) }
        let covered = names.learned(theirs: words(["Ana", "Theo"]) + (50..<130).map { .init("a", Double($0), Double($0) + 0.9) }, mine: words([""]))
        XCTAssertEqual(covered.names(for: [.init("S1", 2, 9), .init("S2", 12, 19), .init("S2", 50, 130)]), ["S1": "Ana", "S2": "Theo"])
        // Without a mark that goes with the talking, nobody is named.
        XCTAssertTrue(names.learned(theirs: words([""]), mine: []).sightings.isEmpty)
    }

    func testNamesDuringTheCall() {
        var names = SpeakerNames()
        names.add(.init(1.5, ["Ana"])); names.add(.init(2.5, ["Ana"])); names.add(.init(6.5, ["Ben"]))
        let hearing = CallHearing(mine: [], theirs: [.init("Hello", 1, 1.4), .init("there.", 1.5, 1.9), .init("Hi", 5.8, 6), .init("Ana.", 6.1, 6.4)], turns: names.glimpses)
        let lines = hearing.lines(start: t, names: ["Ana": "Ana", "Ben": "Ben"])
        XCTAssertEqual(lines.map(\.speaker), ["Ana", "Ben"])
        XCTAssertEqual(lines.map(\.text), ["Hello there.", "Hi Ana."])
        // With one other person there's nothing to tell apart.
        var one = SpeakerNames()
        one.add(people: ["Ana"])
        XCTAssertEqual(CallHearing(mine: [], theirs: hearing.theirs, turns: one.glimpses).lines(start: t).count, 2)
    }

    func testMeetingWindows() {
        XCTAssertEqual(CallApp.meeting(inWindow: "Meet – abc-defg-hij – Browser"), "Google Meet")
        XCTAssertEqual(CallApp.meeting(inWindow: "Meet - Weekly sync - Google Chrome"), "Google Meet")
        XCTAssertEqual(CallApp.meeting(inWindow: "Zoom Meeting"), "Zoom")
        XCTAssertNil(CallApp.meeting(inWindow: "Meet the team"))
        XCTAssertNil(CallApp.meeting(inWindow: "Google Meet: online video calls"))
        XCTAssertNil(CallApp.meeting(inWindow: "Inbox"))
        XCTAssertTrue(CallApp.isCapturing(window: "Meet - abc-defg-hij – Camera and microphone recording - Browser"))
        XCTAssertTrue(CallApp.isCapturing(window: "Meet - abc-defg-hij – Microphone recording - Browser"))
        XCTAssertFalse(CallApp.isCapturing(window: "Meet - abc-defg-hij - Browser"))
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
            transcript.add(.init(speaker: isUser ? nil : CallTranscript.other, text: text, start: at(start), end: at(end)))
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

    // MARK: Voices, names and notes

    private func spoken(_ text: String, from start: Double) -> [CallHearing.Word] {
        text.split(separator: " ").enumerated().map { .init(String($1), start + Double($0) * 0.3, start + Double($0) * 0.3 + 0.25) }
    }

    func testVoicesBecomeLines() {
        let hearing = CallHearing(mine: spoken("Shall we start?", from: 0), theirs: spoken("Yes, I am ready.", from: 2) + spoken("Me too, go on.", from: 4.2),
                                  turns: [.init("S1", 2, 3.3), .init("S2", 4.5, 5.6)])
        let lines = hearing.lines(start: t, names: ["S1": "Ana"])
        XCTAssertEqual(lines.map(\.speaker), [nil, "Ana", "Speaker 1"])
        // The voice changed at the pause, not in the middle of the sentence.
        XCTAssertEqual(lines.map(\.text), ["Shall we start?", "Yes, I am ready.", "Me too, go on."])
        XCTAssertEqual(CallHearing(mine: [], theirs: spoken("Hello there", from: 0)).lines(start: t).map(\.speaker), [CallTranscript.other])
        XCTAssertEqual(CallHearing(mine: [], theirs: [], turns: [.init("S1", 0, 1)]).lines(start: t), [])
    }

    func testEchoIsDropped() {
        let theirs = spoken("We should move the launch to Friday", from: 1)
        // The microphone hears it late and wrong. The user then says something of their own that starts with a word they used.
        let echo = spoken("We should move a lunch to Friday", from: 1.1), own = spoken("Friday works for me", from: 3.4)
        XCTAssertEqual(CallHearing(mine: echo + own, theirs: theirs).withoutEcho().map(\.text), ["Friday", "works", "for", "me"])
        // Talking over someone isn't an echo.
        XCTAssertEqual(CallHearing(mine: spoken("No wait hold on please", from: 1), theirs: theirs).withoutEcho().count, 5)
    }

    func testVoicesGetNames() {
        let turns: [CallHearing.Turn] = [.init("S1", 0, 10), .init("S2", 10, 20), .init("S1", 20, 23)]
        var names = SpeakerNames()
        for second in 1..<10 { names.add(.init(Double(second), ["Ana"])) }
        XCTAssertEqual(names.names(for: turns), ["S1": "Ana"])
        for second in 11..<20 { names.add(.init(Double(second), ["Ben"])) }
        XCTAssertEqual(names.names(for: turns), ["S1": "Ana", "S2": "Ben"])
        // A short turn went to the wrong voice.
        for second in [21.0, 22, 23] { names.add(.init(second, ["Ben"])) }
        XCTAssertEqual(names.corrected(turns).map(\.speaker), ["S1", "S2", "S2"])
        // Shown as talking half the time each: no telling.
        var unclear = SpeakerNames()
        for second in 1..<10 { unclear.add(.init(Double(second), ["Ana", "Ben", "Cleo"])) }
        XCTAssertEqual(unclear.names(for: turns), [:])
        var pair = SpeakerNames()
        pair.add(people: ["Ana"])
        XCTAssertEqual(pair.names(for: [.init("S1", 0, 1)]), ["S1": "Ana"])
    }

    func testNamesInCallWindows() {
        let found = SpeakerLabels.read(["Talking: Ana Costa", "Ben Ito, Computer audio unmuted", "Sam Lee (me), Computer audio muted", "Pin Cleo to your main screen",
                                        "Mute microphone", "Sam Lee is speaking", "Mute Dev Rao’s microphone", "You are muted", "Share screen"], user: "Sam Lee")
        XCTAssertEqual(found.talking, ["Ana Costa"])
        XCTAssertEqual(Set(found.people), ["Ana Costa", "Ben Ito", "Cleo", "Dev Rao"])
    }

    func testMisheardNames() async {
        let terms = ["Supabase", "Qdrant", "Vercel", "Zustand"], ordinary: Set = ["we", "moved", "off", "and", "grant", "would", "do", "it", "i", "will", "draft", "the", "bill"]
        func line(_ text: String) -> CallTranscript.Line { .init(speaker: nil, text: text, start: t, end: t) }
        let doubts = Jargon.doubts(in: ["We moved off superbase, and Grant would do it. I will draft the versal bill."], terms: terms) { ordinary.contains($0.lowercased()) }
        XCTAssertEqual(doubts.filter(\.isCertain).map(\.term).sorted(), ["Supabase", "Vercel"])
        XCTAssertEqual(doubts.filter { !$0.isCertain }.map(\.heard), ["Grant"])
        let notes = CallNotes(isSmall: false) { _, text in text.contains("1. ") ? "Grant fits no person here.\n1" : nil }
        let fixed = await notes.corrected([line("We moved off superbase, and Grant would do it."), line("I like zustand.")], terms: terms, ordinary: ordinary)
        XCTAssertEqual(fixed.map(\.text), ["We moved off Supabase, and Qdrant would do it.", "I like Zustand."])
        // Without an answer only what's certain changes.
        let silent = await CallNotes(isSmall: false) { _, _ in nil }.corrected([line("Off superbase, and Grant would do it.")], terms: terms, ordinary: ordinary)
        XCTAssertEqual(silent.map(\.text), ["Off Supabase, and Grant would do it."])
    }

    func testNotesHoldOnlyWhatWasSaid() async {
        let said: [(String?, String)] = [("Ana", "The server costs $420 a month."), (nil, "Then we switch after March 9th."), ("Ana", "Agreed. I'll write a comparison by Friday."), ("Ben", "Fine.")]
        let lines = said.enumerated().map { CallTranscript.Line(speaker: $1.0, text: $1.1, start: at(Double($0) * 5), end: at(Double($0) * 5 + 4)) }
        let reply = """
        Here are the minutes:
        - POINT [1]: The server costs $420 a month.
        POINT [1] The server costs $900 a month.
        DECISION [2, 3] Switch after March 9.
        TASK [3] Ana: write a comparison by Friday
        TASK [3] Zoe: write a comparison by Friday
        TASK [40] Ana: book flights to Lisbon
        POINT [4] Everybody loved the redesign of the homepage
        """
        XCTAssertEqual(CallNotes.facts(reply, lines: lines).map(\.text), ["The server costs $420 a month.", "Switch after March 9.", "write a comparison by Friday"])
        let written = await CallNotes(isSmall: false) { instructions, _ in instructions == CallNotes.factsPrompt ? reply : "Server switch\n\nYou switch in March." }.write(from: lines)
        XCTAssertEqual(written, """
        Server switch

        You switch in March.

        ## Decisions

        - Switch after March 9.

        ## Next steps

        - **Ana:** Write a comparison by Friday

        ## Discussed

        - The server costs $420 a month.
        """)
        let nothing = await CallNotes(isSmall: false) { _, _ in nil }.write(from: lines)
        XCTAssertNil(nothing)
    }

    func testLongCallsAreSplit() {
        let lines = (0..<50).map { CallTranscript.Line(speaker: "Ana", text: "Sentence number \($0) of the call.", start: at(Double($0)), end: at(Double($0) + 1)) }
        let portions = CallNotes.portions(lines, size: 500)
        XCTAssertGreaterThan(portions.count, 3)
        XCTAssertTrue(portions[0].hasPrefix("[1] Ana: Sentence number 0"))
        for number in 1...50 { XCTAssertTrue(portions.contains { $0.contains("[\(number)] ") }) }
        XCTAssertEqual(CallNotes.topics("Costs: 1, 3\nPlans: 2-2, 3", points: (1...4).map { .init(kind: .point, text: "p\($0)", sources: [0]) }).map(\.points.count), [2, 1, 1])
    }
}
