import XCTest
@testable import NotchCore

final class AppChoiceTests: XCTestCase {
    private let conductor = AgentPlace(name: "Conductor", isAgentApp: true), claude = AgentPlace(name: "Claude", isAgentApp: true), ghostty = AgentPlace(name: "Ghostty")

    private func session(_ id: String, _ place: AgentPlace?) -> AgentSession {
        AgentSession(id: id, cwd: "/w/" + id, state: .working, detail: "", since: Date(timeIntervalSince1970: 0), place: place)
    }

    func testHidesOnlyWhatWasSwitchedOff() {
        var choice = AppChoice()
        let all = [session("a", conductor), session("b", ghostty), session("c", nil)]
        XCTAssertEqual(choice.shown(all).map(\.id), ["a", "b", "c"])
        choice.hidden = ["Conductor"]
        XCTAssertEqual(choice.shown(all).map(\.id), ["b", "c"])
    }

    func testRemembersTerminalsOnce() {
        var choice = AppChoice()
        XCTAssertTrue(choice.add([session("a", ghostty), session("b", ghostty), session("c", claude)]))
        XCTAssertFalse(choice.add([session("d", ghostty)]))
        XCTAssertEqual(choice.all(installed: [conductor, claude]).map(\.name), ["Conductor", "Claude", "Ghostty"])
    }

    func testTheButton() {
        var choice = AppChoice()
        XCTAssertEqual(choice.button(among: [claude, conductor], usual: "Conductor")?.name, "Conductor")
        XCTAssertEqual(choice.button(among: [claude, ghostty], usual: nil)?.name, "Claude")
        XCTAssertNil(choice.button(among: [ghostty], usual: nil))
        choice.pinned = "Ghostty"
        XCTAssertEqual(choice.button(among: [claude, ghostty], usual: nil)?.name, "Ghostty")
        XCTAssertNil(choice.button(among: [claude], usual: nil))
        choice.pinned = ""
        XCTAssertNil(choice.button(among: [claude, conductor], usual: "Conductor"))
    }
}
