import XCTest
@testable import NotchCore

final class NotchCoreTests: XCTestCase {
    private var temp: URL!

    override func setUpWithError() throws {
        temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: temp) }

    private func event(_ name: String, _ extra: [String: Any] = [:]) -> HookEvent {
        let base: [String: Any] = ["session_id": "s1", "cwd": "/Users/me/app", "hook_event_name": name]
        return HookEvent(json: try! JSONSerialization.data(withJSONObject: base.merging(extra) { $1 }))!
    }

    private func run(_ events: [HookEvent]) -> AgentSession? {
        var session: AgentSession?
        for (i, event) in events.enumerated() {
            session = .reduce(session, event, now: Date(timeIntervalSince1970: Double(i)))
        }
        return session
    }

    // MARK: Session state

    func testTurnLifecycle() {
        let start = event("SessionStart", ["source": "startup"]), prompt = event("UserPromptSubmit")
        let bash = event("PreToolUse", ["tool_name": "Bash", "tool_input": ["command": "npm test", "description": "Run tests"]])
        XCTAssertEqual(run([start])?.state, .idle)
        XCTAssertEqual(run([start])?.name, "app")
        let working = run([start, prompt, bash])
        XCTAssertEqual(working?.state, .working)
        XCTAssertEqual(working?.detail, "Run tests")
        XCTAssertEqual(working?.since, Date(timeIntervalSince1970: 1), "since tracks the state, not each tool")
        XCTAssertEqual(run([start, prompt, bash, event("Stop")])?.state, .done)
        XCTAssertEqual(run([start, prompt, event("Interrupt")])?.state, .idle)
        XCTAssertNil(run([start, prompt, event("SessionEnd")]))
    }

    func testPermissionWaitClearsWhenToolRuns() {
        let ask = event("PermissionRequest", ["tool_name": "Bash"])
        XCTAssertEqual(run([event("UserPromptSubmit"), ask])?.state, .needsYou)
        XCTAssertEqual(run([event("UserPromptSubmit"), ask])?.detail, "Wants to use Bash")
        XCTAssertEqual(run([event("UserPromptSubmit"), ask, event("PostToolUse")])?.state, .working)
    }

    func testSubagentDoesNotClearMainAgentsWait() {
        let ask = event("PermissionRequest", ["tool_name": "Bash"])
        let other = event("PostToolUse", ["agent_id": "a1"])
        XCTAssertEqual(run([event("UserPromptSubmit"), ask, other])?.state, .needsYou)
    }

    func testBackgroundSubagentReturnsToDone() {
        let id = ["agent_id": "a1", "tool_name": "Read"]
        let after = [event("UserPromptSubmit"), event("Stop"), event("PreToolUse", id)]
        XCTAssertEqual(run(after)?.state, .done)
        XCTAssertEqual(run(after + [event("PermissionRequest", id)])?.state, .needsYou)
        XCTAssertEqual(run(after + [event("PermissionRequest", id), event("PostToolUse", id)])?.state, .done)
    }

    func testCompactionKeepsWorking() {
        XCTAssertEqual(run([event("UserPromptSubmit"), event("SessionStart", ["source": "compact"])])?.state, .working)
    }

    func testFailureAndQuestion() {
        XCTAssertEqual(run([event("StopFailure", ["error": "rate_limit"])])?.detail, "Rate limit")
        XCTAssertEqual(run([event("PreToolUse", ["tool_name": "AskUserQuestion"])])?.state, .needsYou)
    }

    func testRejectsJunk() {
        XCTAssertNil(HookEvent(json: Data("nope".utf8)))
        XCTAssertNil(HookEvent(json: Data(#"{"session_id":"x"}"#.utf8)))
    }

    func testUrgentFirst() {
        let t = Date(timeIntervalSince1970: 0)
        let list = [
            AgentSession(id: "a", cwd: "/a", state: .done, since: t),
            AgentSession(id: "b", cwd: "/b", state: .working, since: t),
            AgentSession(id: "c", cwd: "/c", state: .needsYou, since: t),
            AgentSession(id: "d", cwd: "/d", state: .working, since: t.addingTimeInterval(5)),
        ]
        XCTAssertEqual(list.sortedForDisplay().map(\.id), ["c", "d", "b", "a"])
    }

    // MARK: Store

    func testStoreRoundTripAndDeadSessions() throws {
        let store = SessionStore(directory: temp.appendingPathComponent("s"))
        try store.apply(event("UserPromptSubmit", ["session_id": "../../evil"]), pid: 1)
        try store.apply(event("UserPromptSubmit"), pid: 2)
        XCTAssertEqual(store.load { _ in true }.count, 2)
        XCTAssertEqual(store.load { $0 == 2 }.map(\.id), ["s1"])
        XCTAssertEqual(store.load { _ in true }.count, 1, "dead session's file is gone")
        try store.apply(event("SessionEnd"), pid: 2)
        XCTAssertTrue(store.load { _ in true }.isEmpty)
    }

    // MARK: Hooks in settings.json

    func testInstallKeepsExistingSettingsAndUninstallRestoresThem() throws {
        let file = temp.appendingPathComponent("settings.json")
        let original = #"{"model":"opus","hooks":{"Stop":[{"hooks":[{"type":"command","command":"say done"}]}]}}"#
        try Data(original.utf8).write(to: file)
        let installer = HookInstaller(executable: "/Users/o'me/Notch.app/Contents/MacOS/Notch", settings: file)

        XCTAssertFalse(installer.isInstalled)
        try installer.install()
        try installer.install()
        XCTAssertTrue(installer.isInstalled)
        let text = try String(contentsOf: file, encoding: .utf8)
        XCTAssertTrue(text.contains("say done"))
        XCTAssertEqual(text.components(separatedBy: HookInstaller.marker).count - 1, HookEvent.names.count, "no duplicates")

        // A moved app needs reconnecting, and doing so replaces the old path.
        let moved = HookInstaller(executable: "/Applications/Notch", settings: file)
        XCTAssertFalse(moved.isInstalled)
        try moved.install()
        XCTAssertFalse(installer.isInstalled)

        try moved.uninstall()
        let after = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as! NSDictionary
        XCTAssertEqual(after, try JSONSerialization.jsonObject(with: Data(original.utf8)) as! NSDictionary)
    }

    func testInvalidSettingsAreLeftAlone() throws {
        let file = temp.appendingPathComponent("settings.json")
        try Data("{ // comment\n}".utf8).write(to: file)
        XCTAssertThrowsError(try HookInstaller(executable: "/x", settings: file).install())
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "{ // comment\n}")
    }

    // MARK: Usage

    func testCountersSurviveWraparound() {
        XCTAssertEqual(CPUTicks(busy: 20, idle: 75).load(since: CPUTicks(busy: .max - 4, idle: 0))!, 0.25, accuracy: 1e-9)
        XCTAssertNil(CPUTicks(busy: 1, idle: 1).load(since: CPUTicks(busy: 1, idle: 1)))
        let old = NetworkCounters(received: ["en0": .max], sent: ["en0": 0])
        let new = NetworkCounters(received: ["en0": 1999, "en5": 9_000_000], sent: ["en0": 500])
        let rate = new.rate(since: old, seconds: 2)!
        XCTAssertEqual(rate.download, 1000)
        XCTAssertEqual(rate.upload, 250)
    }

    func testFormatting() {
        XCTAssertEqual(Format.memory(17_179_869_184), "16.0 GB")
        XCTAssertEqual(Format.disk(494_000_000_000), "494 GB")
        XCTAssertEqual(Format.rate(999_900), "1.0 MB/s")
        XCTAssertEqual(Format.rate(12), "0 KB/s")
        XCTAssertEqual(Format.elapsed(3 * 3600 + 125), "3h 2m")
    }
}
