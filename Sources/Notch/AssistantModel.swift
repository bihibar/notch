import AppKit
import NotchCore

/// One conversation with the assistant, from the shortcut being pressed to the panel closing.
@MainActor @Observable
final class AssistantModel {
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

    private(set) var isOpen = false { didSet { if isOpen != oldValue { onOpen(isOpen) } } }
    private(set) var phase = Phase.ready { didSet { if phase != oldValue { onVoice() } } }
    var draft = ""
    private(set) var messages: [Message] = []
    /// Pictures waiting to go with the next message.
    private(set) var attachments: [Picture] = []
    private(set) var problem: String?
    private(set) var confirmation: Confirmation?
    /// Something asked for can't be done until this is turned on.
    private(set) var permission: Permission?
    /// Text by other people, such as web results or a call, has entered this conversation.
    @ObservationIgnored private(set) var hasOutsideText = false
    /// Someone asked for some fun.
    private(set) var instrument: Instrument? { didSet { if (instrument == nil) != (oldValue == nil) { onPlay(instrument != nil) } } }
    @ObservationIgnored var onPlay: (_ isPlaying: Bool) -> Void = { _ in }
    @ObservationIgnored weak var ai: AIConnection?
    /// Before it closes with the front page to go back to.
    @ObservationIgnored var onBack: () -> Void = {}
    @ObservationIgnored var collapse: () -> Void = {}
    @ObservationIgnored var onOpen: (_ isOpen: Bool) -> Void = { _ in }
    @ObservationIgnored var onCall: (_ isInCall: Bool) -> Void = { _ in }
    /// Who's talking, or whether anyone is, changed.
    @ObservationIgnored var onVoice: () -> Void = {}
    /// Names the user is likely to say.
    @ObservationIgnored var words: () -> [String] = { [] }

    /// Starts serving tools and returns the socket's path.
    @ObservationIgnored var socket: () throws -> String = { throw CocoaError(.fileNoSuchFile) }
    @ObservationIgnored var directory = FileManager.default.temporaryDirectory

    /// Carries out a plain request directly.
    @ObservationIgnored var perform: (QuickCommand) async throws -> String = { _ in throw CocoaError(.featureUnsupported) }
    /// What happened without Claude since its last turn, so it can follow the conversation.
    @ObservationIgnored private var untold: [String] = []

    private let listener = Listener()
    private let speaker = Speaker()
    @ObservationIgnored private var process: AssistantProcess?
    @ObservationIgnored private var isSpeaking = false
    /// Claude is answering, so the next finished event belongs to it.
    @ObservationIgnored private var isAnswering = false
    /// Answers that were interrupted and still have to end.
    @ObservationIgnored private var stale = 0

    /// Answers are text. With this on, they're also spoken while the user talks to it.
    var readsAloud = UserDefaults.standard.bool(forKey: "readsAloud") {
        didSet { UserDefaults.standard.set(readsAloud, forKey: "readsAloud") }
    }
    /// The microphone is about to be on.
    private var isStarting = false { didSet { if isStarting != oldValue { onVoice() } } }
    var isStartingUp: Bool { isStarting || isInCall && live == nil && problem == nil && phase == .ready }
    /// The user is talking, or about to, so their words have the panel to themselves.
    var isHearing: Bool { isInCall || isStarting || phase == .listening }

    /// Talking back and forth, like a phone call. Lasts until the user ends it.
    private(set) var isInCall = false { didSet { if isInCall != oldValue { onCall(isInCall); onVoice() } } }
    @ObservationIgnored private var escape: HotKey?
    /// What the user is saying, once it's sure that they are.
    private(set) var spoken = ""
    /// What they said last.
    private(set) var asked = ""
    /// The answer to it. It stays until they say something else.
    private(set) var drawing = Drawing("")
    @ObservationIgnored private var reply = "" { didSet { drawing = reader.drawing(of: reply, isComplete: isWhole) } }
    @ObservationIgnored private var isWhole = true
    @ObservationIgnored private var reader = Drawing.Reader()
    /// Of the chat, by message. Each piece of an answer that arrives draws the page again, and only the last one has anything new.
    @ObservationIgnored private var readers: [UUID: Drawing.Reader] = [:]

    func drawing(of message: Message, isWhole: Bool) -> Drawing { readers[message.id, default: Drawing.Reader()].drawing(of: message.text, isComplete: isWhole) }
    /// What it's drawing. Stays from one piece to the next, so the line that says so doesn't flicker.
    private var making: String?
    /// What it's doing, in words, until all of the answer is there.
    var status: String? {
        guard case .busy(let status) = phase, confirmation == nil else { return nil }
        return making ?? (messages.last?.isUser == false ? nil : status)
    }
    /// The question and answer before, in case the last words weren't meant for it.
    @ObservationIgnored private var before = (asked: "", reply: "")
    /// Something was started that the microphone would hear, such as music.
    @ObservationIgnored private var endsAfterReply = false
    private(set) var isTalking = false { didSet { if isTalking != oldValue { onVoice() } } }
    let voiceLevel = VoiceLevel()
    private var live: AnyObject?
    @ObservationIgnored private var queued = ""
    @ObservationIgnored private var lastHeard = ""
    @ObservationIgnored private var echo = ""
    @ObservationIgnored private var lastActivity = Date()
    @ObservationIgnored private var callTimer: Timer?
    /// Said since the user's last words, whether or not Claude has started to answer.
    @ObservationIgnored private var hasReplied = false
    @ObservationIgnored var memory: () -> String = { "" }
    @ObservationIgnored var glance: () async -> String = { "" }
    @ObservationIgnored var stopActions: () -> Void = {}
    /// Bumped whenever earlier asynchronous work should no longer count.
    @ObservationIgnored private var turn = 0
    @ObservationIgnored private var expiry: Timer?

    init() {
        listener.onText = { [weak self] in self?.draft = $0 }
        listener.onLevel = { [weak self] in self?.voiceLevel.value = $0 }
        listener.onEnd = { [weak self] heard in
            guard let self, phase == .listening else { return }
            phase = .ready
            if heard { send(spoken: true) }
        }
        speaker.onQuiet = { [weak self] in self?.finishedTalking() }
    }

    // MARK: Opening and closing

    /// The shortcut: start talking, or stop.
    func shortcutPressed() {
        if isHearing { showChat(); return }
        talk()
    }

    /// Stays with talking until Escape. Before macOS 26 it takes one question at a time.
    func talk() {
        if #available(macOS 26.0, *) { startCall() } else {
            open()
            listen()
        }
    }

    /// Goes away once the answer has been seen.
    func endSoon() { endsAfterReply = isInCall }

    func open() {
        expiry?.invalidate()
        guard !isOpen else { return }
        isOpen = true
        problem = nil
        if permission?.isGranted == true { permission = nil }
        // Start it now, so it's ready by the time the question is.
        Task { try? await prepare() }
    }

    func play() {
        guard instrument == nil else { return }
        problem = nil
        instrument = Instrument()
    }

    /// To the front page, wherever the pointer is.
    func goBack() {
        guard isOpen else { return }
        onBack()
        close()
    }

    func close() {
        guard isOpen else { return }
        turn += 1
        endCall()
        stopVoice()
        resolve(false)
        if case .busy = phase { interrupt() }
        phase = .ready
        instrument?.stop()
        instrument = nil
        isOpen = false
        draft = ""
        attachments = []
        // Reopening soon continues the same conversation. Claude takes about as much memory as Notch itself, so it doesn't stay for long.
        expiry = Timer.scheduledTimer(withTimeInterval: 60, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.endConversation() }
        }
    }

    func endConversation() {
        stopProcess()
        permission = nil
        untold = []
        messages = []
        readers = [:]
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
        if isOpen { Task { try? await prepare() } }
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
        // The panel leaves typing to the app in use, so Escape has to reach it from anywhere. Only during a call.
        escape = HotKey(key: 53, modifiers: 0) { [weak self] in
            // Not from inside the shortcut's own handler, which this removes.
            DispatchQueue.main.async { self?.showChat() }
        }
        spoken = ""
        asked = ""
        show("")
        endsAfterReply = false
        queued = ""
        lastHeard = ""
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
            live.onFailure = { [weak self] in
                guard let self else { return }
                endCall()
                problem = Listener.Failure.unavailable.errorDescription
            }
            live.start(locale: locale)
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
        escape = nil
        isTalking = false
        callTimer?.invalidate()
        callTimer = nil
        queued = ""
        if #available(macOS 26.0, *) { (live as? LiveListener)?.stop() }
        live = nil
        voiceLevel.value = 0
        if phase == .listening { phase = .ready }
    }

    private func show(_ reply: String, isWhole: Bool = true) {
        self.isWhole = isWhole
        self.reply = reply
    }

    /// A choice in an answer was clicked. The same as saying it.
    func pick(_ choice: String) {
        if isInCall { said(choice) } else { draft = choice; send() }
    }

    /// Says something that isn't from Claude.
    private func say(_ text: String) {
        hasReplied = true
        spoken = ""
        show(text)
        guard readsAloud else { return }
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
            if LiveTalk.isMeant(text, isOver: false, after: reply) { spoken = text }
            return
        }
        let new = LiveTalk.removingEcho(text, of: speaker.said)
        guard LiveTalk.isStop(new) || LiveTalk.words(new).count >= 2 else { return }
        isTalking = false
        echo = speaker.said
        speaker.stop()
        spoken = new
    }

    private func said(_ heard: String) {
        lastHeard = ""
        let text = LiveTalk.removingEcho(heard, of: speaker.said.isEmpty ? echo : speaker.said).trimmingCharacters(in: .whitespacesAndNewlines)
        echo = ""
        guard isInCall, !text.isEmpty else { return }
        lastActivity = Date()
        defer { spoken = "" }
        if confirmation != nil {
            // Anything but a clear yes leaves the question standing.
            if let answer = LiveTalk.answer(text) { speaker.stop(); isTalking = false; resolve(answer) }
            return
        }
        guard LiveTalk.isMeant(text, isOver: true, after: reply) else { return }
        if LiveTalk.isGoodbye(text) { goBack(); return }
        if LiveTalk.isStop(text) {
            turn += 1
            queued = ""
            speaker.stop()
            isTalking = false
            interrupt()
            phase = .listening
            asked = ""
            show("Stopped.")
            return
        }
        if case .busy = phase { queued += (queued.isEmpty ? "" : " ") + text; asked = queued; return }
        speaker.stop()
        draft = text
        phase = .ready
        send(spoken: true)
    }

    /// What was said while it was still busy.
    private func sendQueued() {
        guard isInCall else { return }
        phase = .listening
        lastActivity = Date()
        guard !queued.isEmpty else {
            guard endsAfterReply else { return }
            endsAfterReply = false
            let current = turn
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { [weak self] in
                if let self, current == turn, isInCall { close() }
            }
            return
        }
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
        voiceLevel.value = 0
        isStarting = false
    }

    func readOutsideText() { hasOutsideText = true }

    // MARK: Asking

    func listen() {
        if case .busy = phase { return }
        stopVoice()
        problem = nil
        draft = ""
        isStarting = true
        turn += 1
        let current = turn
        Task {
            defer { if current == turn { isStarting = false } }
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

    /// Stops listening and shows what was said, with words that weren't sent yet in the field. An answer on its way still arrives.
    func showChat() {
        guard isHearing else { return }
        let unsent = isInCall ? (queued.isEmpty ? lastHeard : queued) : draft
        if isInCall {
            speaker.stop()
            isSpeaking = false
            endCall()
            // After a failure, the question is still there to try again.
            if !unsent.isEmpty { draft = unsent }
        } else { typed(unsent) }
        // Nothing to show.
        if messages.isEmpty, draft.isEmpty, attachments.isEmpty, problem == nil { goBack() }
    }

    /// Typing takes over from talking.
    func typed(_ text: String) {
        if isHearing {
            // Also when the microphone isn't on yet.
            turn += 1
            stopVoice()
            phase = .ready
        }
        draft = text
    }

    func send(spoken: Bool = false) {
        var text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty || !attachments.isEmpty else { return }
        if case .busy = phase { return }
        if messages.isEmpty, attachments.isEmpty, !isInCall, HingeKeys.isInvitation(text) {
            draft = ""
            play()
            return
        }
        hasReplied = false
        making = nil
        if text.isEmpty { text = "What's in this?" }
        stopVoice()
        turn += 1
        let current = turn, images = attachments.map(\.jpeg)
        isSpeaking = spoken && readsAloud
        if isInCall {
            before = (asked, reply)
            asked = text
            show("")
        }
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
                do { try process?.send(text, isDictated: spoken, isCall: isInCall && readsAloud, images: images, screen: screen, window: window); isAnswering = true } catch {
                    // It quit while idle. One fresh start is worth trying.
                    stopProcess()
                    try await prepare()
                    guard current == turn else { return }
                    try process?.send(text, isDictated: spoken, isCall: isInCall && readsAloud, images: images, screen: screen, window: window)
                    isAnswering = true
                }
            } catch {
                guard current == turn else { return }
                fail((error as? ToolError)?.message ?? error.localizedDescription)
            }
        }
    }

    private func prepare() async throws {
        guard process == nil else { return }
        let ai = AI.chosen
        guard let place = await Programs.find(ai.program) else { throw ToolError("Connect Claude or ChatGPT in Settings to ask questions.") }
        guard process == nil else { return }
        var started: AssistantProcess?
        let onEvent: (Assistant.Event) -> Void = { [weak self] event in
            MainActor.assumeIsolated { if let self, self.process === started { self.handle(event) } }
        }
        let onExit = { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.process === started else { return }
                self.process = nil
                if case .busy = self.phase { self.fail("\(ai.name) stopped answering. Check in Settings that you're signed in.") }
            }
        }
        let new: AssistantProcess = switch ai {
        case .claude: try ClaudeProcess(executable: place.executable, path: place.path, socket: socket(), memory: memory(), directory: directory, onEvent: onEvent, onExit: onExit)
        case .chatGPT: try CodexProcess(executable: place.executable, path: place.path, socket: socket(), memory: memory(), directory: directory, onEvent: onEvent, onExit: onExit)
        }
        started = new
        process = new
    }

    /// Another one answers from here on.
    func changedAI() { startOver() }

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
            making = Assistant.status(forTool: name)
            // On a call, silence while something is being done sounds like a dropped line.
            if isInCall, readsAloud, !hasReplied { say("On it.") }
        case .finished(let error):
            if let error { fail(error); return }
            if isInCall { finishAnswer() }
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
                isTalking = true
            }
        }
        guard let answer = messages.last, !answer.isUser else { return }
        if isInCall { show(answer.text, isWhole: !isAnswering) }
        if isAnswering, let next = (isInCall ? drawing : drawing(of: answer, isWhole: false)).next, next != making { making = next }
    }

    private func finishAnswer() {
        guard let answer = messages.last, !answer.isUser else { return }
        guard Assistant.isForSomeoneElse(answer.text) else { show(answer.text); return }
        // Nothing happened, as far as anyone can see.
        messages.removeLast()
        if messages.last?.isUser == true { messages.removeLast() }
        asked = before.asked
        show(before.reply)
    }

    private func fail(_ message: String) {
        phase = .ready
        problem = message
        Task { [ai] in await ai?.look() }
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
        if isInCall, readsAloud { say(question.replacingOccurrences(of: "\n", with: " ") + " Say yes or no.") }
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
