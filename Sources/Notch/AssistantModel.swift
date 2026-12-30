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
    /// Something asked for can't be done until this is turned on.
    @Published private(set) var permission: Permission?
    /// Text by other people, such as web results or a call, has entered this conversation.
    private(set) var hasOutsideText = false
    var collapse: () -> Void = {}
    /// Names the user is likely to say.
    var words: () -> [String] = { [] }

    /// Starts serving tools and returns the socket's path.
    var socket: () throws -> String = { throw CocoaError(.fileNoSuchFile) }
    var directory = FileManager.default.temporaryDirectory

    /// Carries out a plain request directly.
    var perform: (QuickCommand) async throws -> String = { _ in throw CocoaError(.featureUnsupported) }
    /// What happened without Claude since its last turn, so it can follow the conversation.
    private var untold: [String] = []

    private let listener = Listener()
    private let speaker = Speaker()
    private var process: ClaudeProcess?
    private var location: (executable: String, path: String)?
    private var isSpeaking = false
    /// Claude is answering, so the next finished event belongs to it.
    private var isAnswering = false
    /// Answers that were interrupted and still have to end.
    private var stale = 0

    /// Talking back and forth, like a phone call.
    @Published private(set) var isInCall = false
    /// The latest thing said on the call, by either side.
    @Published private(set) var caption = ""
    @Published private(set) var isTalking = false
    let voiceLevel = VoiceLevel()
    private var live: AnyObject?
    private var queued = ""
    private var lastHeard = ""
    private var echo = ""
    private var lastActivity = Date()
    private var callTimer: Timer?
    /// Said since the user's last words, whether or not Claude has started to answer.
    private var hasReplied = false
    var memory: () -> String = { "" }
    var glance: () async -> String = { "" }
    var stopActions: () -> Void = {}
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
        speaker.onQuiet = { [weak self] in self?.finishedTalking() }
    }

    // MARK: Opening and closing

    /// The shortcut: start talking, or hang up.
    func shortcutPressed() {
        if isInCall { close(); return }
        if #available(macOS 26.0, *) { startCall(); return }
        if phase == .listening { close(); return }
        open()
        listen()
    }

    func open() {
        expiry?.invalidate()
        guard !isOpen else { return }
        isOpen = true
        problem = nil
        if permission?.isGranted == true { permission = nil }
        // Start Claude now, so it's ready by the time the question is.
        Task { try? await prepare() }
    }

    func close() {
        guard isOpen else { return }
        turn += 1
        endCall()
        stopVoice()
        resolve(false)
        if case .busy = phase { interrupt() }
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
        permission = nil
        untold = []
        messages = []
    }

    private func stopProcess() {
        process?.stop()
        process = nil
        isAnswering = false
        stale = 0
        hasOutsideText = false
    }

    func startOver() {
        turn += 1
        stopActions()
        stopVoice()
        resolve(false)
        phase = .ready
        problem = nil
        endConversation()
        Task { try? await prepare() }
    }

    // MARK: On a call

    private func interrupt() {
        stopActions()
        guard isAnswering else { return }
        isAnswering = false
        stale += 1
        process?.interrupt()
    }

    @available(macOS 26.0, *) func startCall() {
        open()
        stopVoice()
        if case .busy = phase { turn += 1; interrupt(); phase = .ready }
        isInCall = true
        caption = ""
        queued = ""
        problem = nil
        lastActivity = Date()
        turn += 1
        let current = turn
        Task {
            let allowed = await SystemPrompt.allowing { await Listener.requestAccess() }
            guard current == turn, isInCall else { return }
            guard allowed else { endCall(); problem = Listener.Failure.notAllowed.errorDescription; return }
            guard let locale = await SpeechStream.readyLocale() else { endCall(); problem = Listener.Failure.unavailable.errorDescription; return }
            guard current == turn, isInCall else { return }
            let live = LiveListener()
            live.words = words()
            live.onLevel = { [weak self] in self?.voiceLevel.value = $0 }
            live.onText = { [weak self] in self?.heard($0) }
            live.onUtterance = { [weak self] in self?.said($0) }
            do { try live.start(locale: locale) } catch { endCall(); problem = error.localizedDescription; return }
            self.live = live
            phase = .listening
        }
        // An open microphone costs energy, so a forgotten call ends by itself.
        callTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, case .listening = self.phase, !self.speaker.isSpeaking, Date().timeIntervalSince(self.lastActivity) > 60 else { return }
                self.close()
            }
        }
    }

    private func endCall() {
        guard isInCall else { return }
        isInCall = false
        isTalking = false
        callTimer?.invalidate()
        callTimer = nil
        queued = ""
        if #available(macOS 26.0, *) { (live as? LiveListener)?.stop() }
        live = nil
        voiceLevel.value = 0
        if phase == .listening { phase = .ready }
    }

    /// Says something that isn't from Claude.
    private func say(_ text: String) {
        hasReplied = true
        caption = text
        isTalking = true
        speaker.add(text + "\n")
    }

    private func finishedTalking() {
        guard isInCall else { return }
        isTalking = false
        lastActivity = Date()
        // Whatever the microphone picked up of the reply is done with.
        if #available(macOS 26.0, *), let live = live as? LiveListener, LiveTalk.removingEcho(lastHeard, of: speaker.said).isEmpty { live.discard() }
        lastHeard = ""
    }

    /// Words as they come in. Real ones cut the reply short, as they would between people.
    private func heard(_ text: String) {
        lastHeard = text
        guard speaker.isSpeaking else {
            lastActivity = Date()
            if !text.isEmpty { caption = text }
            return
        }
        let new = LiveTalk.removingEcho(text, of: speaker.said)
        guard LiveTalk.isStop(new) || LiveTalk.words(new).count >= 2 else { return }
        isTalking = false
        echo = speaker.said
        speaker.stop()
        caption = new
    }

    private func said(_ heard: String) {
        lastHeard = ""
        let text = LiveTalk.removingEcho(heard, of: speaker.said.isEmpty ? echo : speaker.said).trimmingCharacters(in: .whitespacesAndNewlines)
        echo = ""
        guard isInCall, !text.isEmpty else { return }
        lastActivity = Date()
        if confirmation != nil {
            // Anything but a clear yes leaves the question standing.
            if let answer = LiveTalk.answer(text) { speaker.stop(); isTalking = false; resolve(answer) }
            return
        }
        if LiveTalk.isGoodbye(text) { close(); return }
        if LiveTalk.isStop(text) {
            turn += 1
            queued = ""
            speaker.stop()
            isTalking = false
            interrupt()
            phase = .listening
            caption = "Stopped."
            return
        }
        if case .busy = phase { queued += (queued.isEmpty ? "" : " ") + text; return }
        speaker.stop()
        draft = text
        phase = .ready
        send(spoken: true)
    }

    /// What was said while it was still busy.
    private func sendQueued() {
        guard isInCall else { return }
        phase = .listening
        guard !queued.isEmpty else { return }
        draft = queued
        queued = ""
        phase = .ready
        send(spoken: true)
    }

    // MARK: Pictures

    func attach(_ pictures: [Picture]) {
        if !pictures.isEmpty { open() }
        attachments = Array((attachments + pictures).prefix(4))
    }

    func detach(_ picture: Picture) { attachments.removeAll { $0 == picture } }

    func attachScreen() {
        Task {
            do { attach([try await Picture.screen()]) }
            catch let error as MissingPermission { needs(error.permission) }
            catch { problem = error.localizedDescription }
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
            let allowed = await SystemPrompt.allowing { await Listener.requestAccess() }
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
        hasReplied = false
        if text.isEmpty { text = "What's in this?" }
        stopVoice()
        turn += 1
        let current = turn, images = attachments.map(\.jpeg)
        isSpeaking = spoken
        messages = messages.suffix(38) + [Message(isUser: true, text: text, pictures: attachments)]
        draft = ""
        attachments = []
        problem = nil
        permission = nil
        phase = .busy("Thinking")
        Task {
            if images.isEmpty, let command = QuickCommand.parse(text, isDictated: spoken) {
                phase = .busy(Assistant.status(forTool: command.tool))
                do {
                    let reply = try await perform(command)
                    untold.append("User: \(text) / You: \(reply)")
                    guard current == turn else { return }
                    append(reply)
                    phase = .ready
                    if isSpeaking { speaker.finish() }
                    sendQueued()
                    return
                } catch {
                    guard current == turn else { return }
                    // Claude takes it from here, knowing what was tried.
                    let reason = (error as? ToolError)?.message ?? error.localizedDescription
                    if reason == ToolError.declined {
                        untold.append("User: \(text) / The user then said no, so it wasn't done.")
                        append("Okay, I didn't do it.")
                        phase = .ready
                        if isSpeaking { speaker.finish() }
                        sendQueued()
                        return
                    }
                    untold.append("For the next request \(command.tool) was already tried: \(reason)")
                    phase = .busy("Thinking")
                }
            }
            let text = untold.isEmpty ? text : text + "\n(Handled already, for context: " + untold.joined(separator: "; ") + ")"
            untold = []
            let screen = AppControl.onScreen()
            let window = images.isEmpty && Assistant.isAboutScreen(text) ? await glance() : ""
            guard current == turn else { return }
            if !window.isEmpty { hasOutsideText = true }
            do {
                try await prepare()
                guard current == turn else { return }
                do { try process?.send(text, isDictated: spoken, isCall: isInCall, images: images, screen: screen, window: window); isAnswering = true } catch {
                    // It quit while idle. One fresh start is worth trying.
                    stopProcess()
                    try await prepare()
                    guard current == turn else { return }
                    try process?.send(text, isDictated: spoken, isCall: isInCall, images: images, screen: screen, window: window)
                    isAnswering = true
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
        let new = try ClaudeProcess(executable: location.executable, path: location.path, socket: socket(), memory: memory(), directory: directory,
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
        if case .finished = event {
            isAnswering = false
            if stale > 0 { stale -= 1; return }
        }
        guard stale == 0 else { return }
        guard case .busy = phase else { return }
        switch event {
        case .textStart:
            if messages.last?.isUser == false { append("\n\n") }
        case .text(let text):
            append(text)
        case .tool(let name):
            if name == "WebSearch" { hasOutsideText = true }
            phase = .busy(Assistant.status(forTool: name))
            // On a call, silence while something is being done sounds like a dropped line.
            if isInCall, !hasReplied { say("On it.") }
        case .finished(let error):
            if let error { fail(error); return }
            phase = .ready
            if isSpeaking { speaker.finish() }
            sendQueued()
        }
    }

    private func append(_ text: String) {
        if messages.last?.isUser == false {
            messages[messages.count - 1].text += text
        } else if !text.allSatisfy(\.isWhitespace) {
            messages.append(Message(isUser: false, text: text))
        }
        if isSpeaking {
            speaker.add(text)
            if isInCall, !text.allSatisfy(\.isWhitespace) {
                hasReplied = true
                caption = messages.last?.text.components(separatedBy: "\n").last { !$0.isEmpty } ?? ""
                isTalking = true
            }
        }
    }

    private func fail(_ message: String) {
        phase = .ready
        problem = message
        if isInCall { say(message) }
        // Put an unanswered question back in the field to try again.
        guard let last = messages.last, last.isUser else { return }
        if draft.isEmpty { draft = last.text }
        if attachments.isEmpty { attachments = last.pictures }
        messages.removeLast()
    }

    // MARK: Permissions

    func needs(_ permission: Permission) { self.permission = permission }

    /// Gets out of the way first, so the panel doesn't cover what's about to open. The conversation is kept.
    func openSettings() {
        guard let permission else { return }
        close()
        collapse()
        permission.openSettings()
    }

    // MARK: Confirming

    func confirm(_ question: String, button: String) async -> Bool {
        guard isOpen else { return false }
        resolve(false)
        if isInCall { say(question.replacingOccurrences(of: "\n", with: " ") + " Say yes or no.") }
        return await withCheckedContinuation {
            confirmation = Confirmation(question: question, button: button, answer: $0)
        }
    }

    func resolve(_ approved: Bool) {
        confirmation?.answer.resume(returning: approved)
        confirmation = nil
    }
}

/// Apart from the rest, because it changes many times a second and only one small view needs it.
@MainActor
final class VoiceLevel: ObservableObject {
    @Published var value = 0.0
}
