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
        XCTAssertEqual(DictatedText.tidy(" Um, I think, uh, we should we should start with the the first page.  New paragraph. That is all. "),
                       "I think, we should start with the first page.\n\nThat is all.")
        // Other languages keep every word: "um" is one in German.
        XCTAssertEqual(DictatedText.tidy("Um die Ecke, die die Katze mag. New line.", language: "de"), "Um die Ecke, die die Katze mag. New line.")
        // Nothing isn't what was said.
        XCTAssertEqual(DictatedText.tidy("Um."), "Um.")
        XCTAssertEqual(DictatedText.tidy(""), "")
    }

    private func words(_ text: String) -> [String] { text.split(separator: " ").map(String.init) }

    func testSoundsOfThinkingAreLeftOut() {
        func tidy(_ text: String) -> String { DictatedText.withoutFillers(words(text)).joined(separator: " ") }
        XCTAssertEqual(tidy("Um, I think, uh, we should go"), "I think, we should go")
        XCTAssertEqual(tidy("Uh the first one"), "The first one")
        XCTAssertEqual(tidy("It works. Um, and then it stops"), "It works. And then it stops")
        XCTAssertEqual(tidy("We should stop, um."), "We should stop.")
        XCTAssertEqual(tidy("Is that right, uh?"), "Is that right?")
        XCTAssertEqual(tidy("We could, uh"), "We could")
        XCTAssertEqual(tidy("That is all. Um."), "That is all.")
        for kept in ["An umbrella, uh-huh, and the ER", "Hmm, the sum of it", "Uhura and Umar said so"] { XCTAssertEqual(tidy(kept), kept) }
    }

    func testStumblesAreSaidOnce() {
        func tidy(_ text: String) -> String { DictatedText.withoutRepeats(words(text)).joined(separator: " ") }
        XCTAssertEqual(tidy("Start with the the first page"), "Start with the first page")
        XCTAssertEqual(tidy("I I think it’s it's fine and and so on"), "I think it’s fine and so on")
        XCTAssertEqual(tidy("We should we should start"), "We should start")
        XCTAssertEqual(tidy("The first the first page"), "The first page")
        XCTAssertEqual(tidy("It was the the."), "It was the.")
        XCTAssertEqual(tidy("Yes I can I can."), "Yes I can.")
        // Said twice on purpose, or not the same thing twice.
        for kept in ["I had had enough", "I know that that is true", "No no no", "Very very good", "He said he said no", "You know you know him",
                     "Again and again and again", "More and more and more", "Day by day by day", "What it was was a mistake", "Log in in the morning",
                     "Look at at least two", "My my", "It was the, the first", "The cat the dog", "Go to to see it", "Bye bye", "Very good, very good.", "No no, no no"] {
            XCTAssertEqual(tidy(kept), kept)
        }
    }

    /// What goes in is what was meant. On the left what was heard, on the right what's typed; where there's only one, it's typed as heard.
    static let meant: [(String, String?)] = [
        ("Um, I think, uh, we should go.", "I think, we should go."),
        ("Er, send it tomorrow.", "Send it tomorrow."),
        ("It was, like, really big.", "It was really big."),
        ("It was, you know, a long day.", "It was a long day."),
        ("You know, it might just work.", "It might just work."),
        ("I I want the the blue one.", "I want the blue one."),
        ("Send it to, send it to Ana today.", "Send it to Ana today."),
        ("We should we should start now.", "We should start now."),
        ("Meet me at five, no, six.", "Meet me at six."),
        ("Meet me at five, no, wait, six.", "Meet me at six."),
        ("Meet me at five, wait no, six.", "Meet me at six."),
        ("Tell Rowan, I mean Ana, about it.", "Tell Ana, about it."),
        ("Send it to Rowan, no, to Ana.", "Send it to Ana."),
        ("Go to the store, I mean, to the market.", "Go to the market."),
        ("Let's meet on Monday, sorry, Tuesday at noon.", "Let's meet on Tuesday at noon."),
        ("Please order two, actually make it three.", "Please order three."),
        ("Book a table for four, or rather five.", "Book a table for five."),
        ("The total is 40, no, 45 dollars.", "The total is 45 dollars."),
        ("It starts in March, I mean April.", "It starts in April."),
        ("Put it on the table, no, on the shelf.", "Put it on the shelf."),
        ("Buy some milk. Scratch that. Buy some eggs.", "Buy some eggs."),
        ("Call the bank and, scratch that, email them today.", "Email them today."),
        ("First point. New line. Second point.", "First point.\nSecond point."),
        ("Sounds good.", "Sounds good"),
        // As recognizers wrote these when they were spoken to them.
        ("Send it to Rowan. No, to Ana.", "Send it to Ana."),
        ("Put it on the table. No, on the shelf.", "Put it on the shelf."),
        ("Go to the store. I mean, to the market.", "Go to the market."),
        ("Send it to send it to Ana today.", "Send it to Ana today."),
        ("Um, I think, ah, we should go.", "I think, we should go."),
        ("Book a table for four, rather five.", "Book a table for five."),
        // What only looks like one of those.
        ("He said, he said no.", nil),
        ("Put it on the table. No, on second thought, leave it there.", nil),
        ("Is it on the table? No, on the shelf.", nil),
        ("Ah, I see what you mean.", nil),
        ("No, I don't think so.", nil),
        ("I like it.", nil),
        ("Actually it works.", nil),
        ("I know that that is true.", nil),
        ("Yes, I mean it.", nil),
        ("I mean, it could work.", nil),
        ("I had had enough.", nil),
        ("He said he said no.", nil),
        ("Very good, very good.", nil),
        ("Sorry, I was late.", nil),
        ("I said yes, sorry, I was late.", nil),
        ("Wait, no one told me.", nil),
        ("There is no milk, no, I checked.", nil),
        ("You know what I mean.", nil),
        ("Do you like, or love, it?", nil),
        ("Scratch that itch for me.", nil),
        ("The ER was full.", nil),
        ("Again and again and again.", nil),
        ("We left at five, no later.", nil),
        ("I met Sam, no, Dan was there.", nil),
        ("It was two, no, I am sure it was two.", nil),
        ("Come at five, actually it works better at six.", nil),
        ("Add a new line to the file.", nil),
    ]

    func testWhatWasMeant() {
        for (heard, meant) in Self.meant { XCTAssertEqual(DictatedText.tidy(heard), meant ?? heard, heard) }
        // Quick enough not to be noticed: under a millisecond each.
        let start = Date()
        for _ in 0..<20 { for (heard, _) in Self.meant { _ = DictatedText.tidy(heard) } }
        XCTAssertLessThan(Date().timeIntervalSince(start) / Double(20 * Self.meant.count), 0.001)
    }

    func testLearningFromWhatTheUserCorrects() {
        let dictionary: Set = ["their", "there", "cube", "control", "the", "cuddle", "you", "talk", "key", "cube", "cattle", "test", "tests", "and", "run", "then", "now"]
        func isWord(_ word: String) -> Bool { dictionary.contains(word.lowercased()) }
        var words = LearnedWords()
        // One word changed, in the middle of a field that had text before.
        XCTAssertEqual(words.learn(typed: "Then run cube cuddle now.", field: "Hello. Then run kubectl now.", isWord: isWord), .learned("kubectl"))
        XCTAssertEqual(words.pairs.map(\.heard), ["cube cuddle"])
        XCTAssertEqual(words.applied(to: "Run Cube cuddle, and the tests."), "Run kubectl, and the tests.")
        XCTAssertEqual(words.names, ["kubectl"])
        // The first and the last word can be the one.
        XCTAssertEqual(words.learn(typed: "Roven is there now", field: "Rowan is there now", isWord: isWord), .learned("Rowan"))
        XCTAssertEqual(words.learn(typed: "Then run the test sweet", field: "Then run the test suite-x", isWord: isWord), .learned("suite-x"))
        // Changed back: it was wrong to learn it.
        XCTAssertEqual(words.learn(typed: "Then run kubectl now.", field: "Then run cube cuddle now.", isWord: isWord), .forgot("kubectl"))
        XCTAssertEqual(words.applied(to: "Run cube cuddle."), "Run cube cuddle.")
        // Nothing to learn from: untouched, an ordinary word for another, numbers and codes, a rewrite, too little around it, or text that's gone.
        for (typed, field) in [("Then run the tests now", "Before. Then run the tests now. After."), ("Put it over their now", "Put it over there now"),
                               ("The code is four two now", "The code is 42 now"), ("The key is cattle now", "The key is x9Kq2 now"),
                               ("Then run the tests now", "Later we could try something else"), ("Run cube", "Run kubectl"), ("Then run the tests now", ""),
                               ("Then run the tests now", "Then start all the checks now")] {
            XCTAssertNil(words.learn(typed: typed, field: field, isWord: isWord), typed)
        }
        XCTAssertEqual(words.pairs.count, 2)

        // The file is the user's to edit: comments, either arrow, and short forms that stand for a whole dictation.
        let file = LearnedWords("# mine\ncube cuddle -> kubectl\nMy Address → 12 Example Street, Springfield\nsign off → Best wishes\nnot a line\n")
        XCTAssertEqual(file.pairs.count, 3)
        XCTAssertEqual(LearnedWords(file.text), file)
        XCTAssertEqual(file.applied(to: "My address."), "12 Example Street, Springfield")
        XCTAssertEqual(file.applied(to: "Send it to my address."), "Send it to my address.")
        XCTAssertEqual(file.applied(to: "Sign off"), "Best wishes")
        XCTAssertEqual(file.applied(to: "cube, cuddle"), "cube, cuddle")
        XCTAssertEqual(file.names, ["kubectl", "Best wishes"])
    }

    func testTwoRecognizersMendEachOther() {
        let known: Set = ["we", "need", "chairs", "for", "the", "wedding", "call", "plumber", "a", "sink", "kitchen", "and", "tables", "big", "cloud", "ask", "to", "look"]
        func mended(_ text: String, _ other: String) -> String { DictatedText.mended(text, with: other) { known.contains($0.lowercased()) } }
        XCTAssertEqual(mended("We need chayaras for the vedin.", "We need chairs for the wedding"), "We need chairs for the wedding.")
        XCTAssertEqual(mended("Plummer, call the plummer.", "plumber call a plumber"), "Plumber, call the plumber.")
        // A real word stays whatever the other heard, and so does what may be a name.
        XCTAssertEqual(mended("Ask Claude to look", "Ask cloud to look"), "Ask Claude to look")
        XCTAssertEqual(mended("We need Zorvex chairs", "We need the chairs"), "We need Zorvex chairs")
        XCTAssertEqual(mended("Call the plumber", "Call a sink"), "Call the plumber")
        // Where the two don't line up word for word, or the other has no word either, nothing is known.
        XCTAssertEqual(mended("We need vedin tables", "We need the big wedding tables"), "We need vedin tables")
        XCTAssertEqual(mended("We need vedin", "We need vedding"), "We need vedin")
        XCTAssertEqual(mended("We need vedin", ""), "We need vedin")
    }

    func testLinesThatWereAskedFor() {
        func tidy(_ text: String) -> String { DictatedText.withLines(words(text)) }
        XCTAssertEqual(tidy("First page. New line. And then the second."), "First page.\nAnd then the second.")
        XCTAssertEqual(tidy("One. New paragraph. Two. new line Three."), "One.\n\nTwo. new line Three.")
        XCTAssertEqual(tidy("Is that all? New Paragraph! Yes."), "Is that all?\n\nYes.")
        XCTAssertEqual(tidy("First point. New line"), "First point.\n")
        XCTAssertEqual(tidy("New line."), "\n")
        // Said about lines, not for one.
        for kept in ["Add a new line to the file.", "Start with the first page new line. And then more.", "A new paragraph. Then more.", "It's new. Line them up.",
                     "That's it. New line of products."] {
            XCTAssertEqual(tidy(kept), kept)
        }
    }

    func testNamesAsTheyAreWritten() {
        let names = ["GitHub", "iTerm", "Notes", "Next", "Visual Studio Code", "QA"]
        XCTAssertEqual(DictatedText.named(words("Push it to github, then open Iterm."), names), words("Push it to GitHub, then open iTerm."))
        // A name that's also a word, or too short to be sure of.
        XCTAssertEqual(DictatedText.named(words("Take notes for the next one, qa included"), names), words("Take notes for the next one, qa included"))
        XCTAssertEqual(DictatedText.named(words("Nothing to do"), []), words("Nothing to do"))
    }

    func testAWordOrTwoHaveNoFullStop() {
        XCTAssertEqual(DictatedText.withoutLoneStop("Sounds good."), "Sounds good")
        XCTAssertEqual(DictatedText.withoutLoneStop("Yes."), "Yes")
        for kept in ["Sounds very good.", "Is it?", "Go!", "Wait...", "The U.S.", "Yes. No.", "Yes", ""] { XCTAssertEqual(DictatedText.withoutLoneStop(kept), kept) }
    }

    func testSpokenMarksAndLists() {
        XCTAssertEqual(DictatedText.tidy("Is it ready question mark, and then tell me."), "Is it ready? And then tell me.")
        XCTAssertEqual(DictatedText.tidy("That is great exclamation mark"), "That is great!")
        XCTAssertEqual(DictatedText.tidy("We are done full stop. next one"), "We are done. Next one")
        XCTAssertEqual(DictatedText.tidy("We need three things. First, bread. Second, some milk. Third, eggs."), "We need three things.\n1. Bread.\n2. Some milk.\n3. Eggs.")
        XCTAssertEqual(DictatedText.tidy("One, call the bank. Two, pay the rent. Three, book the flight."), "1. Call the bank.\n2. Pay the rent.\n3. Book the flight.")
        // As recognizers wrote them.
        XCTAssertEqual(DictatedText.tidy("We need three things, first, bread, second, some milk, third, eggs."), "We need three things.\n1. Bread.\n2. Some milk.\n3. Eggs.")
        XCTAssertEqual(DictatedText.tidy("1. Called the bank, 2. Pay the rent, 3. Book the flight."), "1. Called the bank.\n2. Pay the rent.\n3. Book the flight.")
        XCTAssertEqual(DictatedText.tidy("We need 3 things. First, bread, second, some milk. Third eggs."), "We need 3 things.\n1. Bread.\n2. Some milk.\n3. Eggs.")
        XCTAssertEqual(DictatedText.tidy("That is great news exclamation Mark."), "That is great news!")
        // About the marks, or not a list.
        for kept in ["Put a question mark there.", "The car came to a full stop.", "Add the exclamation mark, please.", "What does this question mark mean?", "Type a period and a comma.",
                     "First, call the bank. Second, pay the rent.", "One, two, three, go!", "The first one was good. The second one was bad. The third one was fine.",
                     "First we wait. Then we go. Third time lucky.", "One day it rained. Two days later it stopped. Three weeks passed.",
                     "The first one was good, the second one was bad, the third one was fine.", "The 1st one was good. The 2nd one was bad. The 3rd one was fine.",
                     "Version 1. 2. 3. are out.", "It costs 1. 2. or 3. dollars."] {
            XCTAssertEqual(DictatedText.tidy(kept), kept, kept)
        }
    }

    func testMessagesAndWhereTheyGo() {
        XCTAssertEqual(DictatedText.asMessage("I'll be there at six."), "I'll be there at six")
        XCTAssertEqual(DictatedText.asMessage("Running late. See you at six."), "Running late. See you at six")
        for kept in ["Are you coming?", "On my way!", "Wait...", "One. Two. Three.", "First line.\nSecond line.", "No stop"] { XCTAssertEqual(DictatedText.asMessage(kept), kept) }
        XCTAssertTrue(AppRules.isChat("com.tinyspeck.slackmacgap"))
        XCTAssertTrue(AppRules.isChat("com.microsoft.teams2"))
        XCTAssertFalse(AppRules.isChat("com.apple.TextEdit"))
        XCTAssertFalse(AppRules.isChat("com.apple.Terminal"))
    }

    func testGoingOnInTheMiddleOfASentence() {
        XCTAssertEqual(DictatedText.joined("Then we left.", after: "and "), "then we left.")
        XCTAssertEqual(DictatedText.joined("Then we left.", after: "word"), " then we left.")
        XCTAssertEqual(DictatedText.joined("It's fine", after: "ok, "), "it's fine")
        // After a sentence, at the start, or where what's in front isn't known.
        XCTAssertEqual(DictatedText.joined("Then we left.", after: "done. "), "Then we left.")
        XCTAssertEqual(DictatedText.joined("Then we left.", after: "\n"), "Then we left.")
        XCTAssertEqual(DictatedText.joined("Then we left.", after: nil), "Then we left.")
        // A name, "I", something spelled out, and another language keep their capital.
        XCTAssertEqual(DictatedText.joined("Paris is nice", after: "and "), "Paris is nice")
        XCTAssertEqual(DictatedText.joined("I think so", after: "and "), "I think so")
        XCTAssertEqual(DictatedText.joined("THE END", after: "and "), "THE END")
        XCTAssertEqual(DictatedText.joined("Die Katze", after: "und ", language: "de"), "Die Katze")
        // A line break has nothing in front of it.
        XCTAssertEqual(DictatedText.joined("\nNext", after: "word"), "\nNext")
    }

    func testAPauseIsWorthReading() {
        var pace = DictationPace()
        for _ in 0..<10 { XCTAssertFalse(pace.add(power: 0.1, seconds: 0.1)) }
        XCTAssertEqual(pace.spoken, 1, accuracy: 0.001)
        XCTAssertFalse(pace.add(power: 0.0005, seconds: 0.1))
        XCTAssertFalse(pace.add(power: 0.0005, seconds: 0.1))
        XCTAssertTrue(pace.add(power: 0.0005, seconds: 0.1))
        XCTAssertTrue(pace.isBehind)
        pace.willRead()
        // Nothing new was said since.
        XCTAssertFalse(pace.add(power: 0.0005, seconds: 0.1))
        XCTAssertFalse(pace.isBehind)
        XCTAssertFalse(pace.add(power: 0.1, seconds: 0.1))
        for _ in 0..<2 { XCTAssertFalse(pace.add(power: 0.0005, seconds: 0.1)) }
        XCTAssertTrue(pace.add(power: 0.0005, seconds: 0.1))
        // A cough isn't speech yet.
        var short = DictationPace()
        XCTAssertFalse(short.add(power: 0.1, seconds: 0.1))
        for _ in 0..<5 { XCTAssertFalse(short.add(power: 0.0005, seconds: 0.1)) }
    }

    func testFinishedSentencesAreNotReadAgain() {
        typealias Word = CallHearing.Word
        // For the recognizer a word lasts until the next one, so the breaths come from how loud it was.
        let heard = [Word("One", 0.2, 0.6), Word("two.", 0.6, 1.6), Word("Three", 1.6, 5), Word("four,", 5, 6), Word("five.", 6, 7.1), Word("Six", 7.1, 10.2), Word("seven.", 10.2, 10.8)]
        let breaths = [0.9...1.5, 5.3...5.9, 6.4...7.0]
        // After the last sentence with a breath behind it, and never after the last word.
        XCTAssertEqual(DictationPace.seam(in: heard, from: 0, breaths: breaths)?.count, 5)
        XCTAssertEqual(DictationPace.seam(in: heard, from: 0, breaths: breaths)?.at ?? 0, 6.7, accuracy: 0.001)
        XCTAssertEqual(DictationPace.seam(in: heard, from: 0, breaths: [0.9...1.5, 5.3...5.9])?.count, 2)
        // Too short to be worth it, said without a breath, or a breath without a sentence before it.
        XCTAssertNil(DictationPace.seam(in: Array(heard.dropLast(2)), from: 0, breaths: breaths))
        XCTAssertNil(DictationPace.seam(in: heard, from: 1.3, breaths: breaths))
        XCTAssertNil(DictationPace.seam(in: heard, from: 0, breaths: []))
        XCTAssertNil(DictationPace.seam(in: heard, from: 0, breaths: [5.3...5.9, 10.9...11.5]))
        XCTAssertNil(DictationPace.seam(in: [], from: 0, breaths: breaths))
        // Something was said in the breath, only quietly: it mustn't fall between the two parts.
        XCTAssertNil(DictationPace.seam(in: [Word("One.", 0, 2), Word("Two", 2, 4), Word("three", 4, 11)], from: 0, breaths: [1...4]))
        // So much follows the last breath that cutting there saves nothing.
        XCTAssertNil(DictationPace.seam(in: [Word("One.", 0, 2), Word("Two", 2, 20)], from: 0, breaths: [1...2]))

        // Two sentences and the start of a third, with a second of silence after each.
        var pace = DictationPace()
        func hear(_ seconds: Double, power: Float) { for _ in 0..<Int(seconds * 10) { _ = pace.add(power: power, seconds: 0.1) } }
        for _ in 0..<2 { hear(5, power: 0.1); hear(1, power: 0.0005) }
        hear(2, power: 0.1)
        let first = [Word("One", 0, 2), Word("two.", 2, 6), Word("Three", 6, 9), Word("four.", 9, 12), Word("Five", 12, 14)]
        pace.settle(first, from: 0)
        XCTAssertEqual(pace.settled, "One two. Three four.")
        XCTAssertEqual(pace.from, 11.5, accuracy: 0.001)
        // An answer to an older question changes nothing.
        pace.settle(first, from: 0)
        XCTAssertEqual(pace.settled, "One two. Three four.")
        XCTAssertEqual(pace.from, 11.5, accuracy: 0.001)
        // And what's left is too short to cut again.
        pace.settle([Word("Five", 12, 14)], from: pace.from)
        XCTAssertEqual(pace.settled, "One two. Three four.")
    }

    func testKeyHasToComeUpAfterEscape() {
        var key = TalkKey()
        XCTAssertEqual(key.press(at: 0), .start)
        key.reset(unlessDown: true)
        XCTAssertNil(key.release(at: 2))
        XCTAssertEqual(key.press(at: 3), .start)
    }
}
