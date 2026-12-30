import AppKit
import NotchCore

/// One conversation with the assistant, from the shortcut being pressed to the panel closing.
@MainActor
final class AssistantModel: ObservableObject {
    enum Phase: Equatable {
        case ready
        case listening
        /// Working, with what it's doing.
        case busy(String)
    }

    struct Confirmation {
        var question: String
        var button: String
        var answer: CheckedContinuation<Bool, Never>
    }

    struct Message: Identifiable, Equatable {
        let id = UUID()
        var isUser: Bool
        var text: String
        var pictures: [Picture] = []
    }

    @Published private(set) var isOpen = false
    @Published private(set) var phase = Phase.ready
    @Published var draft = ""
    @Published private(set) var messages: [Message] = []
    /// Pictures waiting to go with the next message.
    @Published private(set) var attachments: [Picture] = []
    @Published private(set) var problem: String?
    @Published private(set) var level = 0.0
    @Published private(set) var confirmation: Confirmation?
    /// Text by other people, such as web results or a call, has entered this conversation.
    private(set) var hasOutsideText = false
    /// Names the user is likely to say.
    var words: () -> [String] = { [] }

    /// Starts serving tools and returns the socket's path.
    var socket: () throws -> String = { throw CocoaError(.fileNoSuchFile) }
    var directory = FileManager.default.temporaryDirectory

    private let listener = Listener()
    private let speaker = Speaker()
    private var process: ClaudeProcess?
    private var location: (executable: String, path: String)?
    private var isSpeaking = false
    /// Bumped whenever earlier asynchronous work should no longer count.
    private var turn = 0
    private var expiry: Timer?

    init() {
        listener.onText = { [weak self] in self?.draft = $0 }
        listener.onLevel = { [weak self] in self?.level = $0 }
        listener.onEnd = { [weak self] heard in
            guard let self, phase == .listening else { return }
            phase = .ready
            if heard { send(spoken: true) }
        }
    }

    // MARK: Opening and closing

    /// The shortcut: open and listen, stop listening, or listen again.
    func shortcutPressed() {
        if phase == .listening { close(); return }
        open()
        listen()
    }

    func open() {
        expiry?.invalidate()
        guard !isOpen else { return }
        isOpen = true
        problem = nil
        // Start Claude now, so it's ready by the time the question is.
        Task { try? await prepare() }
    }

    func close() {
        guard isOpen else { return }
        turn += 1
        stopVoice()
        resolve(false)
        if case .busy = phase { endConversation() }
        phase = .ready
        isOpen = false
        draft = ""
        attachments = []
        // Reopening soon continues the same conversation.
        expiry = Timer.scheduledTimer(withTimeInterval: 300, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.endConversation() }
        }
    }

    func endConversation() {
        stopProcess()
        messages = []
    }

    private func stopProcess() {
        process?.stop()
        process = nil
        hasOutsideText = false
    }

    func startOver() {
        turn += 1
        stopVoice()
        resolve(false)
        phase = .ready
        problem = nil
        endConversation()
        Task { try? await prepare() }
    }

    // MARK: Pictures

    func attach(_ pictures: [Picture]) {
        if !pictures.isEmpty { open() }
        attachments = Array((attachments + pictures).prefix(4))
    }

    func detach(_ picture: Picture) { attachments.removeAll { $0 == picture } }

    func attachScreen() {
        Task {
            do { attach([try await Picture.screen()]) } catch { problem = error.localizedDescription }
        }
    }

    private func stopVoice() {
        listener.stop()
        speaker.stop()
        level = 0
    }

    func readOutsideText() { hasOutsideText = true }

    // MARK: Asking

    func listen() {
        if case .busy = phase { return }
        stopVoice()
        problem = nil
        draft = ""
        turn += 1
        let current = turn
        Task {
            let allowed = await Listener.requestAccess()
            guard current == turn, isOpen else { return }
            do {
                guard allowed else { throw Listener.Failure.notAllowed }
                listener.words = words()
                try await listener.prepare()
                guard current == turn, isOpen else { return }
                try listener.start()
                phase = .listening
            } catch {
                problem = error.localizedDescription
            }
        }
    }

    /// Typing takes over from talking.
    func typed(_ text: String) {
        if phase == .listening {
            stopVoice()
            phase = .ready
        }
        draft = text
    }

    func send(spoken: Bool = false) {
        var text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty || !attachments.isEmpty else { return }
        if case .busy = phase { return }
        if text.isEmpty { text = "What's in this?" }
        stopVoice()
        turn += 1
        let current = turn, images = attachments.map(\.jpeg)
        isSpeaking = spoken
        messages = messages.suffix(38) + [Message(isUser: true, text: text, pictures: attachments)]
        draft = ""
        attachments = []
        problem = nil
        phase = .busy("Thinking")
        Task {
            do {
                try await prepare()
                guard current == turn else { return }
                do { try process?.send(text, isDictated: spoken, images: images) } catch {
                    // It quit while idle. One fresh start is worth trying.
                    stopProcess()
                    try await prepare()
                    guard current == turn else { return }
                    try process?.send(text, isDictated: spoken, images: images)
                }
            } catch {
                guard current == turn else { return }
                fail((error as? ToolError)?.message ?? error.localizedDescription)
            }
        }
    }

    private func prepare() async throws {
        if location == nil { location = await ClaudeProcess.locate() }
        guard let location else { throw ToolError("Notch needs Claude Code to answer questions. Install it, then try again.") }
        guard process == nil else { return }
        var started: ClaudeProcess?
        let new = try ClaudeProcess(executable: location.executable, path: location.path, socket: socket(), directory: directory,
            onEvent: { [weak self] event in
                MainActor.assumeIsolated { if let self, self.process === started { self.handle(event) } }
            }, onExit: { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.process === started else { return }
                    self.process = nil
                    if case .busy = self.phase {
                        self.fail("Claude Code stopped. Run claude in Terminal to check that it's signed in.")
                    }
                }
            })
        started = new
        process = new
    }

    private func handle(_ event: Assistant.Event) {
        guard case .busy = phase else { return }
        switch event {
        case .textStart:
            if messages.last?.isUser == false { append("\n\n") }
        case .text(let text):
            append(text)
        case .tool(let name):
            if name == "WebSearch" { hasOutsideText = true }
            phase = .busy(Assistant.status(forTool: name))
        case .finished(let error):
            if let error { fail(error); return }
            phase = .ready
            if isSpeaking { speaker.finish() }
        }
    }

    private func append(_ text: String) {
        if messages.last?.isUser == false {
            messages[messages.count - 1].text += text
        } else if !text.allSatisfy(\.isWhitespace) {
            messages.append(Message(isUser: false, text: text))
        }
        if isSpeaking { speaker.add(text) }
    }

    private func fail(_ message: String) {
        phase = .ready
        problem = message
        // Put an unanswered question back in the field to try again.
        guard let last = messages.last, last.isUser else { return }
        if draft.isEmpty { draft = last.text }
        if attachments.isEmpty { attachments = last.pictures }
        messages.removeLast()
    }

    // MARK: Confirming

    func confirm(_ question: String, button: String) async -> Bool {
        guard isOpen else { return false }
        resolve(false)
        return await withCheckedContinuation {
            confirmation = Confirmation(question: question, button: button, answer: $0)
        }
    }

    func resolve(_ approved: Bool) {
        confirmation?.answer.resume(returning: approved)
        confirmation = nil
    }
}
