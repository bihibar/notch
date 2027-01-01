import XCTest
@testable import NotchCore

final class WelcomeTests: XCTestCase {
    private func facts(_ change: (inout Welcome.Facts) -> Void = { _ in }) -> Welcome.Facts {
        var facts = Welcome.Facts()
        (facts.hasClaudeCode, facts.canDictate) = (true, true)
        change(&facts)
        return facts
    }

    func testOnlyNewcomersSeeIt() {
        XCTAssertTrue(Welcome.isNewcomer(hasFolder: false, hasHooks: false, saved: []))
        XCTAssertTrue(Welcome.isNewcomer(hasFolder: false, hasHooks: false, saved: ["NSWindow Frame x", "AppleLanguages", "com.apple.sound"]))
        XCTAssertFalse(Welcome.isNewcomer(hasFolder: true, hasHooks: false, saved: []))
        XCTAssertFalse(Welcome.isNewcomer(hasFolder: false, hasHooks: true, saved: []))
        XCTAssertFalse(Welcome.isNewcomer(hasFolder: false, hasHooks: false, saved: ["ai"]))
    }

    func testOpensOnItUntilItsDoneOrSomethingCantWait() {
        XCTAssertTrue(Welcome.opens(.open, isUrgent: false))
        XCTAssertFalse(Welcome.opens(.open, isUrgent: true))
        XCTAssertFalse(Welcome.opens(.done, isUrgent: false))
    }

    func testLinesThatDontApplyArentThere() {
        XCTAssertEqual(facts().lines, [.ai, .agents, .dictation, .ears, .apps, .login])
        // Before macOS 26.
        XCTAssertEqual(facts { $0.canDictate = false }.lines, [.ai, .agents, .apps, .login])
        // Without Claude Code there's nothing to set up: the others are followed as they are.
        XCTAssertEqual(facts { $0.hasClaudeCode = false }.lines, [.ai, .dictation, .ears, .apps, .login])
    }

    func testConnectingAnAI() {
        var step = facts().step(.ai)
        XCTAssertTrue(step.isWaiting)
        XCTAssertNil(step.button)
        step = facts { $0.ai = .missing }.step(.ai)
        XCTAssertEqual(step.button, "See how")
        step = facts { $0.ai = .signedOut("ChatGPT") }.step(.ai)
        XCTAssertEqual([step.detail, step.button], ["With your ChatGPT account", "Sign in"])
        XCTAssertFalse(step.isWaiting)
        // Pressed: it can still be pressed again.
        step = facts { $0.ai = .signedOut("Claude"); $0.asked = [.ai] }.step(.ai)
        XCTAssertTrue(step.isWaiting)
        XCTAssertEqual(step.button, "Sign in")
        XCTAssertFalse(step.isDone)
        // Signed in, in the terminal or here.
        step = facts { $0.ai = .connected("Claude"); $0.asked = [.ai] }.step(.ai)
        XCTAssertEqual(step, Welcome.Step(title: "Ask it anything", detail: "Claude answers", isDone: true))
    }

    func testFollowingSaysWhatItChangesAndIsDoneOnlyWithHooks() {
        XCTAssertEqual(facts().step(.agents), Welcome.Step(title: "See your coding agents", detail: "Adds hooks to Claude Code's settings", button: "Follow"))
        XCTAssertEqual(facts { $0.hasProblem = true }.step(.agents).button, "Try again")
        XCTAssertTrue(facts { $0.followsAgents = true; $0.hasProblem = true }.step(.agents).isDone)
    }

    func testDictationIsDoneOnceSomethingWasSaid() {
        XCTAssertEqual(facts().step(.dictation).button, "Allow")
        XCTAssertEqual(facts { $0.microphone = .denied }.step(.dictation).button, "Open Settings")
        var step = facts { $0.microphone = .allowed }.step(.dictation)
        XCTAssertEqual(step, Welcome.Step(title: "Type by talking", detail: "Now hold 🌐 and say something"))
        // The first time, its model may still be on its way. Trying then would only fail.
        step = facts { $0.microphone = .allowed; $0.isPreparing = true }.step(.dictation)
        XCTAssertEqual([step.detail, "\(step.isWaiting)", "\(step.button == nil)"], ["Getting ready, just this once", "true", "true"])
        XCTAssertEqual(facts { $0.isPreparing = true }.step(.dictation).button, "Allow")
        step = facts { $0.microphone = .allowed; $0.isListening = true }.step(.dictation)
        XCTAssertEqual([step.detail, "\(step.isWaiting)"], ["Listening", "true"])
        step = facts { $0.microphone = .allowed; $0.hasDictated = true; $0.heard = "Hello there" }.step(.dictation)
        XCTAssertEqual(step, Welcome.Step(title: "Type by talking", detail: "“Hello there”", isDone: true))
        XCTAssertEqual(facts { $0.hasDictated = true }.step(.dictation).detail, "Hold 🌐 in any app")
    }

    func testTheLargeDownloadSaysSoAndIsOnlyStartedByHand() {
        XCTAssertEqual(facts().step(.ears), Welcome.Step(title: "Understand you better", detail: "For dictation and calls. 231 MB, once", button: "Download"))
        let running = facts { $0.asked = [.ears]; $0.isFetching = true }.step(.ears)
        XCTAssertTrue(running.isWaiting)
        XCTAssertNil(running.button)
        XCTAssertEqual(facts { $0.asked = [.ears] }.step(.ears).button, "Try again")
        XCTAssertTrue(facts { $0.asked = [.ears]; $0.hearsBetter = true }.step(.ears).isDone)
    }

    func testPermissionsTickWhenGrantedNotWhenPressed() {
        XCTAssertEqual(facts().step(.apps).button, "Allow")
        let asked = facts { $0.asked = [.apps] }.step(.apps)
        XCTAssertEqual([asked.detail, asked.button], ["Turn it on under Accessibility", "Open Settings"])
        XCTAssertFalse(asked.isDone)
        XCTAssertTrue(facts { $0.usesApps = true }.step(.apps).isDone)
        XCTAssertEqual(facts().step(.login).button, "Turn on")
        XCTAssertEqual(facts { $0.asked = [.login] }.step(.login).button, "Open Settings")
        XCTAssertTrue(facts { $0.opensAtLogin = true }.step(.login).isDone)
    }

    func testTheNextOneAndTheEnd() {
        var all = facts()
        XCTAssertEqual(all.next, .ai)
        // Done out of order: the first that's left is next, and no line goes away.
        (all.followsAgents, all.usesApps) = (true, true)
        XCTAssertEqual(all.next, .ai)
        all.ai = .connected("Claude")
        XCTAssertEqual(all.next, .dictation)
        XCTAssertEqual(all.lines.count, 6)
        XCTAssertFalse(all.isFinished)
        (all.hasDictated, all.opensAtLogin) = (true, true)
        XCTAssertEqual(all.next, .ears)
        all.hearsBetter = true
        XCTAssertTrue(all.isFinished)
        XCTAssertNil(all.next)
        // Nothing asks for a button once it's done, and every title stays what it was.
        XCTAssertTrue(all.lines.allSatisfy { all.step($0).button == nil && all.step($0).title == facts().step($0).title })
    }

    func testDetailsFitOneLine() {
        var every = [facts(), facts { $0.ai = .missing; $0.hasProblem = true; $0.microphone = .denied; $0.asked = [.apps, .login] }, facts { $0.microphone = .allowed; $0.isPreparing = true; $0.isFetching = true },
                     facts { $0.ai = .signedOut("ChatGPT"); $0.microphone = .allowed }, facts { $0.ai = .signedOut("ChatGPT"); $0.asked = [.ai] }]
        every.append(facts { $0.ai = .connected("ChatGPT"); $0.followsAgents = true; $0.hasDictated = true; $0.usesApps = true; $0.opensAtLogin = true; $0.hearsBetter = true })
        every.append(facts { $0.asked = [.ears] })
        for facts in every { for line in facts.lines { XCTAssertLessThanOrEqual(facts.step(line).detail.count, 40, facts.step(line).detail) } }
    }
}
