import AppKit
import NotchCore

/// Who answers questions and writes up calls. Both work with an account the user already has, through a program that's signed in to it.
enum AI: String, CaseIterable {
    case claude, chatGPT

    var name: String { self == .claude ? "Claude" : "ChatGPT" }
    /// The program that's signed in.
    var program: String { self == .claude ? "claude" : "codex" }
    var programName: String { self == .claude ? "Claude Code" : "Codex" }
    /// How to get one of them, for whoever has neither.
    static let guide = URL(string: "https://github.com/bihibar/notch#connect-an-ai")!
    var download: URL { URL(string: self == .claude ? "https://claude.com/claude-code" : "https://developers.openai.com/codex/cli")! }

    static var chosen: AI {
        get { UserDefaults.standard.string(forKey: "ai").flatMap(AI.init(rawValue:)) ?? .claude }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "ai") }
    }

    /// One question, one answer, no tools.
    static func ask(_ prompt: String, about text: String, directory: URL) async -> String? {
        switch chosen {
        case .claude: return await ClaudeProcess.ask(prompt, about: text, directory: directory)
        case .chatGPT: return await CodexProcess.ask(prompt, about: text, directory: directory)
        }
    }

    enum State { case missing, signedOut, connected }

    func look() async -> State {
        guard let place = await Programs.find(program) else { return .missing }
        let arguments = self == .claude ? ["auth", "status"] : ["login", "status"]
        let result = await Command.run(place.executable, arguments, timeout: 10, environment: ["PATH": place.path, Assistant.environmentKey: "1"])
        if self == .chatGPT { return result.output.localizedCaseInsensitiveContains("not logged in") || !result.ok ? .signedOut : .connected }
        // Older versions can't say. Then asking is the only way to find out.
        guard let start = result.output.firstIndex(of: "{"), let status = try? JSONSerialization.jsonObject(with: Data(result.output[start...].utf8)) as? [String: Any] else { return .connected }
        return status["loggedIn"] as? Bool == false ? .signedOut : .connected
    }

    /// Signing in happens in the browser. The program that starts it runs in a terminal window, where it can also ask for a code.
    func signIn(in directory: URL) async {
        guard let place = await Programs.find(program) else { return }
        let file = directory.appendingPathComponent("Sign in to \(name).command")
        let quoted = "'" + place.executable.replacingOccurrences(of: "'", with: "'\\''") + "'"
        let text = "#!/bin/zsh -l\nclear\n\(quoted) \(self == .claude ? "auth login" : "login") && echo && echo 'You can close this window and go back to Notch.'\nrm -f \"$0\"\n"
        guard (try? Data(text.utf8).write(to: file)) != nil else { return }
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
        NSWorkspace.shared.open(file)
    }
}

/// Which are ready to use.
@MainActor @Observable
final class AIConnection {
    private(set) var states: [AI: AI.State] = [:]
    private(set) var chosen = AI.chosen
    @ObservationIgnored var onChange: () -> Void = {}
    @ObservationIgnored private var isLooking = false

    /// Known for sure, so nothing flashes by while it's being looked up.
    var isMissing: Bool { states.count == AI.allCases.count && !states.values.contains(.connected) }

    /// For the first steps: the one in use, or the one that's closest to it.
    var found: Welcome.AI {
        if states[chosen] == .connected { return .connected(chosen.name) }
        if let ai = AI.allCases.first(where: { states[$0] == .connected }) { return .connected(ai.name) }
        guard states.count == AI.allCases.count else { return .unknown }
        return AI.allCases.first { states[$0] == .signedOut }.map { .signedOut($0.name) } ?? .missing
    }

    func choose(_ ai: AI) {
        guard ai != chosen else { return }
        AI.chosen = ai
        chosen = ai
        onChange()
    }

    /// `isNew` leaves out those that are connected already.
    func look(isNew: Bool = false) async {
        guard !isLooking else { return }
        isLooking = true
        defer { isLooking = false }
        let old = isNew ? states : [:]
        @Sendable func state(of ai: AI) async -> AI.State { old[ai] == .connected ? .connected : await ai.look() }
        async let claude = state(of: .claude), chatGPT = state(of: .chatGPT)
        let new = [AI.claude: await claude, .chatGPT: await chatGPT]
        if new != states { states = new }
        // The one that works, if only one does.
        if new[chosen] != .connected, let other = AI.allCases.first(where: { new[$0] == .connected }) { choose(other) }
    }
}
