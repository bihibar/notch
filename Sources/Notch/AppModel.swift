import AppKit
import AVFoundation
import Combine
import ServiceManagement
import NotchCore

@MainActor @Observable
final class AppModel {
    private(set) var sessions: [AgentSession] = [] { didSet { combine() } }
    private(set) var usage = SystemUsage()
    private(set) var isConnected = false
    private(set) var connectError: String?
    private(set) var isExpanded = false
    private(set) var visits = 0
    /// Running timers and set alarms, the next one first.
    private(set) var timers: [Countdown] = [] { didSet { updateBar() } }
    /// Counting down, unlike alarms.
    private var countdowns: [Countdown] { timers.filter { $0.alarm == nil } }
    /// Timers and alarms that went off and haven't been dismissed.
    private(set) var ringing: [Countdown] = [] { didSet { onPinned() } }
    private(set) var conductor = ConductorStore.Snapshot() { didSet { combine() } }
    var page = Page.home
    /// Keeps the hooks in Claude Code's settings. On unless the user turns it off.
    private(set) var connectsClaude = AppModel.first.isNew ? false : UserDefaults.standard.object(forKey: "connectsClaude") as? Bool ?? true
    let assistant = AssistantModel()
    let calls = CallsModel()
    let media = MediaModel()
    let dictation = Dictation()
    let ai = AIConnection()
    @ObservationIgnored private var callChanges: AnyCancellable?
    /// Something that keeps the panel open began or ended.
    @ObservationIgnored var onPinned: () -> Void = {}
    /// A chat was opened or closed.
    @ObservationIgnored var onChat: (_ isOpen: Bool) -> Void = { _ in }
    /// Something started, stopped or changed playing.
    @ObservationIgnored var onMedia: () -> Void = {}
    /// There's more or less to show beside the notch.
    @ObservationIgnored var onBar: () -> Void = {}
    /// Gives typing back to the app in use.
    @ObservationIgnored var releaseKeyboard: () -> Void = {}

    enum Page { case home, welcome, conductor, settings, chat, call, calls }

    /// Size of the physical notch (or of the stand-in on displays without one).
    var notchSize = CGSize(width: 180, height: 32)
    /// False on displays where the notch is only drawn.
    @ObservationIgnored var hasNotch = false
    /// Measured by the view, used to know when the pointer has left.
    @ObservationIgnored var panelSize = CGSize.zero

    private let store = SessionStore()
    private let installer = HookInstaller(executable: Bundle.main.executablePath ?? CommandLine.arguments[0])
    private let sampler = UsageSampler()
    private let conductorStore = ConductorStore()
    private let otherAgents = OtherAgents()
    private let sessionQueue = DispatchQueue(label: "sessions", qos: .userInitiated)
    @ObservationIgnored private var isReloading = false
    @ObservationIgnored private var reloadsAgain = false
    @ObservationIgnored private var ticks = 0
    private let samplerQueue = DispatchQueue(label: "usage", qos: .utility)
    @ObservationIgnored private var watcher: DispatchSourceFileSystemObject?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var ring: DispatchSourceTimer?
    @ObservationIgnored private var toolSocket: SocketServer?
    @ObservationIgnored private lazy var actions = MacActions(model: self)
    @ObservationIgnored private(set) lazy var memory = Memory(directory: store.directory.deletingLastPathComponent())

    /// What sits beside the notch. A call being transcribed comes first, then an agent that needs the user, then any other call, then a
    /// running timer.
    /// Something playing shares the place of the agents.
    enum BarItem: Equatable {
        /// What's on the other side of the notch from the agents. There's always something, so they never have to move.
        enum Beside: Equatable { case playing, paused, app(String?) }
        case dictation(Dictation.Phase)
        /// `since` is nil until it's being transcribed.
        case call(since: Date?)
        /// It should be transcribed, but something is in the way.
        case callProblem
        /// Its notes are being written.
        case callNotes(CallsModel.Step)
        /// They're done, a moment ago.
        case callReady
        case agents(AgentState, count: Int, beside: Beside)
        case timer(Countdown)
        case media
    }

    /// The user is on the way to another desktop or in Mission Control. Only the notch itself belongs on the screen then.
    @ObservationIgnored var isAway = false
    private(set) var bar: BarItem?
    private(set) var wingWidth: CGFloat = 0

    /// Kept, and changed only when it's really different: the notch is on screen all day, and agents report something every second.
    private func updateBar() {
        let (active, until) = recentlyDone.shown(allSessions, now: Date()), new: BarItem?
        fade?.cancel()
        fade = until.map { until in
            let work = DispatchWorkItem { [weak self] in self?.updateBar() }
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0, until.timeIntervalSinceNow) + 0.05, execute: work)
            return work
        }
        // The user is talking to it right now.
        if dictation.phase != .off { new = .dictation(dictation.phase) }
        // A call comes first even when an agent needs the user: the microphone is on, and that should never be hidden.
        else if case .transcribing(_, let since) = calls.phase { new = .call(since: since) }
        else if calls.hasFailed { new = .callProblem }
        else if active.first?.state != .needsYou, case .detected = calls.phase { new = .call(since: nil) }
        else if active.first?.state != .needsYou, case .writing = calls.phase { new = .callNotes(calls.step) }
        else if active.first?.state != .needsYou, calls.ready != nil { new = .callReady }
        else if let first = active.first, first.state == .needsYou || countdowns.isEmpty { new = .agents(first.state, count: active.count, beside: media.isPlaying ? .playing : media.rows.isEmpty ? .app(first.place?.path) : .paused) }
        else { new = countdowns.first.map(BarItem.timer) ?? (media.isPlaying ? .media : nil) }
        let width: CGFloat
        switch new {
        case nil: width = 0
        // The same whatever plays, so nothing shifts when it's paused.
        case .agents: width = 46
        case .media: width = 36
        // A mark, and waves on the other side. A call needs the room for itself.
        case .call, .callProblem: width = 46
        case .callNotes, .callReady: width = 62
        case .dictation: width = 46
        case .timer(let timer): width = timer.end.timeIntervalSinceNow >= 3600 ? 72 : 56
        }
        guard new != bar || width != wingWidth else { return }
        bar = new
        wingWidth = width
        onBar()
    }

    /// Pages for reading get more room and a darker background.
    var isReading: Bool { (page == .call || page == .calls) && !assistant.isOpen }
    var pageWidth: CGFloat { page == .calls && !assistant.isOpen ? PanelContent.readingWidth : PanelContent.width }
    /// The past call that's being read.
    var note: CallsModel.Note?

    /// The computer's numbers are with the settings.
    var showsUsage: Bool { page == .settings && !assistant.isOpen }
    /// The front page is unfolded. Closing the panel folds it again.
    var showsMore = false

    /// Beside the notch, something that's done goes away again after a moment. The list keeps it.
    @ObservationIgnored private var recentlyDone = RecentlyDone()
    @ObservationIgnored private var fade: DispatchWorkItem?

    /// Claude Code sessions, and Conductor's chats that they don't already cover.
    private(set) var allSessions: [AgentSession] = []
    /// With those in apps the user switched off.
    @ObservationIgnored private(set) var everySession: [AgentSession] = []

    /// Which apps the user wants in the notch.
    private(set) var apps = AppModel.savedApps
    /// Apps for agents on this Mac.
    private(set) var installed = AppModel.findApps()

    private static var savedApps: AppChoice {
        UserDefaults.standard.data(forKey: "apps").flatMap { try? JSONDecoder().decode(AppChoice.self, from: $0) } ?? AppChoice()
    }

    private static func findApps() -> [AgentPlace] {
        AgentPlace.agentApps.compactMap { bundle in
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle).map { AgentPlace(bundle: bundle, name: $0.deletingPathExtension().lastPathComponent, path: $0.path) }
        }.sorted { $0.name < $1.name }
    }

    func lookForApps() {
        let found = Self.findApps()
        if found != installed { installed = found }
    }

    var appList: [AgentPlace] { apps.all(installed: installed) }
    /// The one with a button on the front page.
    var appButton: AgentPlace? { apps.button(among: appList, usual: conductor.workspaces.isEmpty ? nil : "Conductor") }

    func show(_ app: AgentPlace, _ isShown: Bool) {
        if isShown { apps.hidden.remove(app.name) } else { apps.hidden.insert(app.name) }
        saveApps()
        combine()
    }

    /// Pressed again, there's no button.
    func pin(_ app: AgentPlace) {
        apps.pinned = appButton?.name == app.name ? "" : app.name
        saveApps()
    }

    private func saveApps() { UserDefaults.standard.set(try? JSONEncoder().encode(apps), forKey: "apps") }

    func open(_ app: AgentPlace) {
        if app.name == "Conductor", !conductor.workspaces.isEmpty { page = .conductor; return }
        guard let path = app.path else { return }
        NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: path), configuration: .init())
    }

    private func combine() {
        let known = Set(sessions.map(\.id))
        let new = conductor.sessions.isEmpty ? sessions : (sessions + conductor.sessions.filter { !known.contains($0.id) }).sortedForDisplay()
        if new != everySession {
            everySession = new
            var choice = apps
            if choice.add(new) { apps = choice; saveApps() }
        }
        let shown = apps.shown(new)
        if shown != allSessions { allSessions = shown }
        updateBar()
    }

    /// The Conductor workspace a session is in, if any.
    func workspace(of session: AgentSession) -> ConductorWorkspace? {
        let id = conductor.owners[session.id]
        return conductor.workspaces.first { $0.id == id || (!$0.path.isEmpty && (session.cwd == $0.path || session.cwd.hasPrefix($0.path + "/"))) }
    }

    func open(_ workspace: ConductorWorkspace) {
        if let link = Conductor.link(workspace: workspace.id, session: workspace.activeSession) { NSWorkspace.shared.open(link) }
    }

    func newTask(in workspace: ConductorWorkspace) {
        if let link = Conductor.link(newTask: nil, repoPath: workspace.repoPath) { NSWorkspace.shared.open(link) }
    }

    /// Fresh from Conductor.
    func conductorWorkspaces() async -> [ConductorWorkspace] {
        let store = conductorStore
        let new = await withCheckedContinuation { done in samplerQueue.async { done.resume(returning: store.loadIfChanged()) } }
        if let new { conductor = new }
        return conductor.workspaces
    }

    /// Names the user is likely to say.
    private var spokenNames: [String] {
        let running = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.compactMap(\.localizedName)
        return Array((["Conductor", "Claude", "Slack"] + running + Set(conductor.workspaces.map(\.repo)).sorted()
            + conductor.workspaces.prefix(40).map(\.name)).prefix(100))
    }

    // MARK: A running session's chat

    struct Chat: Equatable {
        enum State: Equatable { case ready, sending, sent, failed(String) }
        var session: AgentSession
        var host: SessionHost?
        /// The last thing the agent said or asked.
        var message: String?
        /// What the user just answered, until the agent says something new.
        var sent: String?
        var state = State.ready
    }

    private(set) var chat: Chat? { didSet { if (chat == nil) != (oldValue == nil) { onChat(chat != nil) } } }
    var reply = ""

    /// What a session said last, and a field to answer it. Its app stays where it is.
    func openChat(_ session: AgentSession) {
        let owner = workspace(of: session), id = conductor.chats[session.id], visit = visits
        opening = session.id
        Task {
            let host = Task.detached { owner.map { SessionHost.conductor(workspace: $0, chat: id) } ?? SessionHost.find(session) }
            let message = Task.detached { LastAnswer.find(session, chat: id) }
            // Known before the page shows, or the panel would grow again for each. Hardly ever takes this long.
            async let quickHost = host.value(within: .milliseconds(150)), quickMessage = message.value(within: .milliseconds(150))
            let new = Chat(session: session, host: await quickHost ?? nil, message: await quickMessage ?? nil)
            guard opening == session.id, isExpanded, visits == visit, page == .home else { return }
            // Nothing to read or to write here, so straight to where there is.
            if new.message == nil, let host = new.host, !host.takesMessages { await host.show(); return }
            chat = new
            page = .chat
            if new.host == nil {
                let late = await host.value
                if chat?.session.id == session.id { chat?.host = late }
            }
            if new.message == nil, let late = await message.value, chat?.session.id == session.id, chat?.message == nil { chat?.message = late }
        }
    }

    /// Clicked, and about to show.
    @ObservationIgnored private var opening: String?

    /// Brings the open chat's own window to the front.
    func showChat() {
        guard let host = chat?.host else { return }
        Task { await host.show() }
    }

    private func readChat(_ session: AgentSession) {
        let own = conductor.chats[session.id]
        Task {
            let message = await Task.detached { LastAnswer.find(session, chat: own) }.value
            guard var now = chat, now.session.id == session.id, let message, now.message != message else { return }
            now.message = message
            if now.state != .sending { now.sent = nil }
            chat = now
        }
    }

    func sendReply() {
        let written = reply, text = written.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !text.isEmpty, var current = chat, let host = current.host, current.state != .sending else { return }
        // Where it's going to be right away, so the page moves only once. It's back in the field if it can't be sent.
        let before = current.sent
        (current.state, current.sent) = (.sending, text)
        chat = current
        reply = ""
        Task {
            do {
                try await actions.reply(text, in: host)
                if chat?.session.id == current.session.id {
                    chat?.state = .sent
                }
            } catch {
                if chat?.session.id == current.session.id {
                    chat?.state = .failed((error as? ToolError)?.message ?? error.localizedDescription)
                    chat?.sent = before
                    if reply.isEmpty { reply = written }
                }
            }
        }
    }

    func closeChat() {
        // The other page first. Without either, the panel would shrink to nothing and grow back.
        if page == .chat { page = .home }
        chat = nil
        reply = ""
    }

    /// Back from the assistant, the front page stays for a moment even if the pointer is elsewhere. That page is taller, so the pointer often is.
    private(set) var lingers = false
    @ObservationIgnored private var lingering = 0

    func linger() {
        lingers = true
        lingering += 1
        let current = lingering
        if page != .call { page = .home }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            if let self, current == lingering { stopLingering() }
        }
    }

    func stopLingering() {
        guard lingers else { return }
        lingers = false
        DispatchQueue.main.async { [self] in onPinned() }
    }

    /// Something needs to stay on screen even when the pointer is elsewhere.
    var isPinned: Bool { lingers || isGreeting || dictation.isPinned || assistant.isOpen || chat?.state == .sending || page == .chat && !reply.isEmpty || !ringing.isEmpty }

    /// The notch plus room for status on both sides when there is any.
    var collapsedSize: CGSize {
        CGSize(width: notchSize.width + wingWidth * 2, height: notchSize.height)
    }

    func start() {
        isConnected = installer.isInstalled
        keepConnected()
        try? store.prepare()
        let descriptor = Darwin.open(store.directory.path, O_EVTONLY)
        if descriptor >= 0 {
            let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: .write, queue: .main)
            source.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.reloadSessions() } }
            source.setCancelHandler { close(descriptor) }
            source.resume()
            watcher = source
        }
        assistant.directory = store.directory.deletingLastPathComponent()
        assistant.socket = { [weak self] in
            guard let self else { throw CocoaError(.fileNoSuchFile) }
            return try serveTools()
        }
        assistant.memory = { [weak self] in self?.memory.summary() ?? "" }
        assistant.glance = { [weak self] in await self?.actions.glance() ?? "" }
        assistant.stopActions = { [weak self] in self?.actions.stop() }
        assistant.perform = { [weak self] in
            guard let self else { throw ToolError("Notch is closing.") }
            return try await actions.perform($0.tool, $0.input).text
        }
        assistant.words = { [weak self] in self?.spokenNames ?? [] }
        calls.words = assistant.words
        calls.projects = { [weak self] in Array(Set(self?.conductor.workspaces.map(\.repoPath) ?? [])).sorted() }
        calls.directory = assistant.directory.appendingPathComponent("calls", isDirectory: true)
        calls.onMoved = { [weak self] old, new in if self?.note == old { self?.note = new } }
        calls.start()
        // Published values arrive just before they change.
        callChanges = calls.objectWillChange.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.callChanged() }
        media.onChange = { [weak self] in self?.updateBar(); self?.onMedia() }
        media.start()
        dictation.words = assistant.words
        dictation.canStart = { [weak self] in self?.assistant.isHearing == false }
        dictation.onMicrophone = { [weak self] isOn in if isOn { self?.media.hold() } else { self?.media.release() } }
        dictation.onChange = { [weak self] in self?.updateBar() }
        dictation.onPinned = { [weak self] in DispatchQueue.main.async { self?.onPinned() } }
        dictation.keeps = { [weak self] in self?.heard($0) ?? false }
        if stage == .open { openWelcome() }
        dictation.start()
        assistant.ai = ai
        // It would play along with it.
        assistant.onPlay = { [weak self] isPlaying in if isPlaying { self?.media.hold() } else { self?.media.release() } }
        ai.onChange = { [weak self] in self?.assistant.changedAI() }
        // Once everything else is up.
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in Task { await self?.ai.look() } }
        restoreTimers()
        sampleUsage()
        refreshConductor()
        schedule()
    }

    private func serveTools() throws -> String {
        if let toolSocket { return toolSocket.path }
        let path = assistant.directory.appendingPathComponent("assistant.sock").path
        let server = ToolServer { [weak self] tool, input in
            guard let self else { throw ToolError("Notch is closing.") }
            return try await self.actions.perform(tool, input)
        }
        let socket = try SocketServer(path: path, server: server)
        toolSocket = socket
        return socket.path
    }

    // MARK: Timers

    func addTimer(_ countdown: Countdown) {
        timers = (timers + [countdown]).sorted { $0.end < $1.end }
        saveTimers()
    }

    func cancelTimers(label: String?) -> Int {
        let before = timers.count
        timers.removeAll { $0.alarm == nil && (label == nil || $0.label.localizedCaseInsensitiveCompare(label!) == .orderedSame) }
        saveTimers()
        return before - timers.count
    }

    /// One at the same time takes the other's place.
    func addAlarm(_ alarm: Countdown) {
        timers.removeAll { $0.alarm == alarm.alarm && $0.end == alarm.end }
        addTimer(alarm)
    }

    func cancelAlarms(at time: Alarm?) -> Int {
        let before = timers.count
        timers.removeAll { $0.alarm.map { time == nil || $0.hour == time!.hour && $0.minute == time!.minute } ?? false }
        saveTimers()
        return before - timers.count
    }

    /// Nine minutes, like every alarm clock.
    func snooze(_ alarm: Countdown) {
        dismissRinging()
        let end = Date().addingTimeInterval(9 * 60), time = Calendar.current.dateComponents([.hour, .minute], from: end)
        addTimer(Countdown(label: alarm.label, end: end, alarm: Alarm(hour: time.hour ?? 0, minute: time.minute ?? 0)))
    }

    func cancel(_ countdown: Countdown) {
        timers.removeAll { $0.id == countdown.id }
        saveTimers()
    }

    func dismissRinging() { ringing = [] }

    private func restoreTimers() {
        guard let data = UserDefaults.standard.data(forKey: "timers"),
              let saved = try? JSONDecoder().decode([Countdown].self, from: data) else { return }
        // One that ran out while the app was closed is old news, but an alarm still rings if it's only just late.
        let now = Date()
        timers = saved.compactMap { $0.end > now || $0.alarm != nil && $0.end > now.addingTimeInterval(-1800) ? $0 : again($0, after: now) }
            .sorted { $0.end < $1.end }
        saveTimers()
    }

    private func saveTimers() {
        UserDefaults.standard.set(try? JSONEncoder().encode(timers), forKey: "timers")
        ring?.cancel()
        ring = nil
        guard let next = timers.first else { return }
        // By the clock on the wall. Other timers stand still while the Mac sleeps, and an alarm would be late by a whole night.
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(wallDeadline: .now() + next.end.timeIntervalSinceNow)
        timer.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.timerEnded() } }
        timer.resume()
        ring = timer
    }

    private func timerEnded() {
        let now = Date()
        let ended = timers.filter { $0.end <= now }
        timers = (timers.filter { $0.end > now } + ended.compactMap { again($0, after: now) }).sorted { $0.end < $1.end }
        saveTimers()
        guard !ended.isEmpty else { return }
        ringing += ended
        // An alarm has to wake someone: ten minutes instead of one.
        chime(ringing.map(\.id), times: ringing.contains { $0.alarm != nil } ? 200 : 20)
    }

    /// The next time an alarm that repeats rings.
    private func again(_ countdown: Countdown, after now: Date) -> Countdown? {
        guard let alarm = countdown.alarm, !alarm.days.isEmpty, let end = alarm.next(after: now) else { return nil }
        return Countdown(label: countdown.label, end: end, alarm: alarm)
    }

    /// Repeats every three seconds until dismissed.
    private func chime(_ ids: [UUID], times: Int) {
        guard times > 0, !ringing.isEmpty, ringing.map(\.id) == ids else {
            if times == 0, ringing.map(\.id) == ids { ringing = [] }
            return
        }
        NSSound(named: "Glass")?.play()
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in self?.chime(ids, times: times - 1) }
    }

    // MARK: Assistant

    func statusReport() -> String {
        var lines: [String] = []
        if let memory = usage.memory { lines.append("Memory: \(Format.memory(memory.used)) of \(Format.memory(memory.total))") }
        if let cpu = usage.cpu { lines.append("CPU: \(Format.percent(cpu))") }
        if let disk = usage.disk { lines.append("Disk: \(Format.disk(disk.used)) used of \(Format.disk(disk.total))") }
        if let download = usage.download { lines.append("Network: \(Format.rate(download)) down, \(Format.rate(usage.upload ?? 0)) up") }
        if let battery = usage.battery {
            lines.append("Battery: \(Format.percent(battery.fraction)), \(battery.isPluggedIn ? "plugged in" : "on battery")")
        }
        let now = Date()
        lines += timers.map { timer in
            guard let alarm = timer.alarm else { return "Timer \(timer.label): \(timer.remaining(at: now)) left" }
            return "Alarm \(timer.label): \(Alarm.describe(timer.end, now: now))\(alarm.repeats.map { ", \($0)" } ?? "")"
        }
        lines += everySession.map { "\($0.name), \($0.label): \($0.stateName), \($0.detail), for \(Format.elapsed(now.timeIntervalSince($0.since)))" }
        if everySession.isEmpty { lines.append("No agents running") }
        return lines.joined(separator: "\n")
    }

    func read(_ note: CallsModel.Note) {
        self.note = note
        page = .calls
        // Read, so it's no longer news.
        calls.dismiss(note)
    }

    private var wasTranscribing = false

    private func callChanged() {
        let isTranscribing = calls.isTranscribing
        if isTranscribing, !wasTranscribing, isExpanded, page == .home { page = .call }
        if calls.phase == .none, page == .call { page = .home }
        wasTranscribing = isTranscribing
        updateBar()
    }

    func setExpanded(_ expanded: Bool) {
        guard expanded != isExpanded else { return }
        isExpanded = expanded
        calls.isShown = expanded
        if expanded {
            // Back before it had closed, it goes on where it was.
            if !isClosed { schedule(); return }
            isClosed = false
            visits += 1
            // What's being said is what one looks for during a call.
            if calls.isTranscribing { page = .call }
            else if Welcome.opens(stage, isUrgent: !ringing.isEmpty || calls.hasNews) { openWelcome() }
            else if page == .welcome { page = .home }
            // The settings it's read from can be long, and opening doesn't wait for them.
            sessionQueue.async { [installer] in
                let isInstalled = installer.isInstalled
                DispatchQueue.main.async { MainActor.assumeIsolated {
                    if self.isConnected != isInstalled { self.isConnected = isInstalled }
                    self.keepConnected()
                } }
            }
            refreshConductor()
            // Signed in meanwhile, or installed.
            if ai.isMissing { Task { await ai.look() } }
            // Rates need a recent reading to compare with, so take one now and show the next.
            samplerQueue.async { [sampler] in _ = sampler.sample() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                if self?.isExpanded == true { self?.sampleUsage() }
            }
        }
        schedule()
    }

    @ObservationIgnored private var isClosed = true

    /// Out of sight, so the next time begins at the front page, or at the first steps while there are any.
    func didClose() {
        guard !isExpanded else { return }
        isClosed = true
        page = .home
        chat = nil
        note = nil
        showsMore = false
        dictation.didClose()
        // The last moment was seen, or missed. Either way it isn't shown twice.
        if stage == .open, welcome.isFinished { closeWelcome() }
        // There before it opens, or the front page would be seen giving way to it.
        if stage == .open { openWelcome() }
    }

    // MARK: First steps

    /// Whoever has used Notch before never sees the first steps by themselves, and keeps the hooks they have. Decided once, before
    /// anything of Notch's own is written.
    private static let first: (stage: Welcome.Stage, isNew: Bool) = {
        let defaults = UserDefaults.standard
        if let stage = defaults.string(forKey: "welcome").flatMap(Welcome.Stage.init(rawValue:)) { return (stage, false) }
        let saved = Bundle.main.bundleIdentifier.flatMap { defaults.persistentDomain(forName: $0) }.map { Array($0.keys) } ?? []
        let isNew = Welcome.isNewcomer(hasFolder: FileManager.default.fileExists(atPath: NSHomeDirectory() + "/.notch"),
                                       hasHooks: HookInstaller(executable: Bundle.main.executablePath ?? CommandLine.arguments[0]).isInstalled, saved: saved)
        defaults.set((isNew ? Welcome.Stage.open : .done).rawValue, forKey: "welcome")
        // A newcomer is asked before Claude Code's settings are changed.
        if isNew { defaults.set(false, forKey: "connectsClaude") }
        return (isNew ? .open : .done, isNew)
    }()

    private(set) var stage = AppModel.first.stage
    /// The very first time, the panel comes out by itself: the app has no window and no icon in the Dock to show where it is.
    @ObservationIgnored private(set) var greets = AppModel.first.isNew
    private(set) var isGreeting = false
    /// What can't be watched and has to be looked at: permissions, and what's on the disk.
    private(set) var looked = AppModel.look()

    private static func look() -> Welcome.Facts {
        var facts = Welcome.Facts()
        facts.canDictate = Dictation.isAvailable
        facts.hasDictated = UserDefaults.standard.bool(forKey: "welcome.dictated")
        return facts
    }

    /// The list as it stands.
    var welcome: Welcome.Facts {
        var facts = looked
        facts.ai = ai.found
        facts.followsAgents = isConnected
        facts.hasProblem = connectError != nil
        facts.isListening = dictation.phase == .listening || dictation.phase == .writing
        return facts
    }

    func greet() {
        guard greets else { return }
        greets = false
        // Already found.
        guard !isExpanded else { return }
        isGreeting = true
        onPinned()
        endGreeting(after: 20)
    }

    /// Not in the middle of a try, and not before its words have been read.
    private func endGreeting(after seconds: Double) {
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            guard let self, isGreeting else { return }
            let isTrying = dictation.phase != .off || dictation.isPinned
            if isTrying || Date() < lastTry + 8 { endGreeting(after: 1) } else { stopGreeting() }
        }
    }
    @ObservationIgnored private var lastTry = Date.distantPast

    /// The pointer has found it, or it has been there long enough. Clicks elsewhere don't count: the first one closes the download's window.
    func stopGreeting() {
        guard isGreeting else { return }
        isGreeting = false
        DispatchQueue.main.async { [self] in onPinned() }
    }

    /// Which lines there are is settled before it shows, so none arrives while it's being read.
    func openWelcome() {
        looked.hasClaudeCode = FileManager.default.fileExists(atPath: NSHomeDirectory() + "/.claude")
        looked.heard = nil
        lookAtPermissions()
        page = .welcome
    }

    private func lookAtPermissions() {
        var new = looked
        new.usesApps = Permission.accessibility.isGranted
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: new.microphone = .allowed
        case .notDetermined: new.microphone = .unasked
        default: new.microphone = .denied
        }
        new.isPreparing = new.canDictate && !Dictation.isReady
        (new.hearsBetter, new.isFetching) = (calls.isPrepared, calls.isPreparing)
        if new != looked { looked = new }
    }

    /// Once a second while the list is on screen, so a line is ticked the moment it's true, also when that was done in System Settings
    /// or a terminal. What takes longer to find out is asked every third time, and only while it's still open.
    func lookAtWelcome(_ tick: Int) async {
        lookAtPermissions()
        guard tick % 3 == 0 else { return }
        if looked.isPreparing { Dictation.prepare() }
        if !looked.opensAtLogin {
            let opens = await AtLogin.look()
            if opens != looked.opensAtLogin { looked.opensAtLogin = opens }
        }
        if looked.hasClaudeCode, !isConnected {
            let isInstalled: Bool = await withCheckedContinuation { (done: CheckedContinuation<Bool, Never>) in sessionQueue.async { [installer] in done.resume(returning: installer.isInstalled) } }
            if isInstalled != isConnected { isConnected = isInstalled }
        }
        if case .connected = ai.found {} else { await ai.look(isNew: tick > 0) }
    }

    func press(_ line: Welcome.Line) {
        switch line {
        case .ai:
            guard let ai = AI.allCases.first(where: { self.ai.states[$0] == .signedOut }) else { NSWorkspace.shared.open(AI.guide); return }
            looked.asked.insert(.ai)
            Task { await ai.signIn(in: assistant.directory) }
        case .agents: setConnectsClaude(true)
        case .dictation:
            guard looked.microphone == .unasked else { Permission.open("Privacy_Microphone"); return }
            Task {
                _ = await SystemPrompt.allowing { await AVCaptureDevice.requestAccess(for: .audio) }
                lookAtPermissions()
            }
        case .ears:
            looked.asked.insert(.ears)
            calls.prepare()
            lookAtPermissions()
        case .apps:
            looked.asked.insert(.apps)
            Permission.accessibility.openSettings()
        case .login:
            guard !looked.asked.contains(.login) else { SMAppService.openSystemSettingsLoginItems(); return }
            try? SMAppService.mainApp.register()
            AtLogin.last = SMAppService.mainApp.status == .enabled
            looked.opensAtLogin = AtLogin.last
            if !AtLogin.last { looked.asked.insert(.login) }
        }
    }

    /// Something was dictated. While the list waits for a try, the words are its answer and aren't typed anywhere.
    private func heard(_ text: String) -> Bool {
        let isTry = isExpanded && page == .welcome && !looked.hasDictated
        if !looked.hasDictated {
            looked.hasDictated = true
            UserDefaults.standard.set(true, forKey: "welcome.dictated")
        }
        if isTry { (looked.heard, lastTry) = (text, Date()) }
        return isTry
    }

    /// Finished or put away. From here on it comes only from the settings, and goes back there.
    func closeWelcome() {
        let wasOpen = stage == .open
        stage = .done
        UserDefaults.standard.set(Welcome.Stage.done.rawValue, forKey: "welcome")
        if page == .welcome { page = wasOpen ? .home : .settings }
    }

    func setConnectsClaude(_ connects: Bool) {
        connectsClaude = connects
        UserDefaults.standard.set(connects, forKey: "connectsClaude")
        change { connects ? try installer.install() : try installer.uninstall() }
    }

    /// Connects without asking again, for example after the settings file was replaced.
    private func keepConnected() {
        // Only the installed copy: a test build would leave hooks pointing at a file that's about to go.
        guard connectsClaude, !isConnected, Bundle.main.bundlePath.contains("/Applications/"),
              FileManager.default.fileExists(atPath: NSHomeDirectory() + "/.claude") else { return }
        change { try installer.install() }
    }

    private func change(_ edit: () throws -> Void) {
        do {
            try edit()
            connectError = nil
        } catch {
            connectError = error.localizedDescription
        }
        isConnected = installer.isInstalled
    }

    /// Every second while the panel is open; rarely otherwise, and then only to notice agents that have quit.
    private func schedule() {
        timer?.invalidate()
        let timer = Timer(timeInterval: isExpanded ? 1 : 10, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        timer.tolerance = isExpanded ? 0.1 : 4
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        reloadSessions()
    }

    private func refresh() {
        // Claude Code's sessions are announced by the folder watcher. The others have to be looked for.
        ticks += 1
        if !isExpanded || ticks % 3 == 0 { reloadSessions() }
        if isExpanded, showsUsage, ticks % 2 == 0 { sampleUsage() }
        if isExpanded, page == .home, ticks % 2 == 0 { media.lookAtTabs() }
        if isExpanded, page == .chat, let chat, ticks % 2 == 0 { readChat(chat.session) }
        // Costs one file check unless Conductor wrote something.
        if !isExpanded || ticks % 3 == 0 { refreshConductor() }
        // An hour left takes more room than fifty minutes.
        if !countdowns.isEmpty { updateBar() }
    }

    private func refreshConductor() {
        samplerQueue.async { [conductorStore] in
            guard let new = conductorStore.loadIfChanged() else { return }
            DispatchQueue.main.async { self.conductor = new }
        }
    }

    private func sampleUsage() {
        samplerQueue.async { [sampler] in
            let usage = sampler.sample()
            DispatchQueue.main.async { self.usage = usage }
        }
    }

    /// Agents write several times for each thing they do. Read away from the main thread, and at most four times a second.
    private func reloadSessions() {
        guard !isReloading else { reloadsAgain = true; return }
        isReloading = true
        sessionQueue.async { [store, otherAgents] in
            let new = otherAgents.complete(store.load(isAlive: AgentProcess.isAlive)).map { session in
                var session = session
                // Says only that something was written.
                session.updatedAt = session.since
                return session
            }
            DispatchQueue.main.async { MainActor.assumeIsolated { if new != self.sessions { self.sessions = new } } }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                MainActor.assumeIsolated {
                    self.isReloading = false
                    if self.reloadsAgain { self.reloadsAgain = false; self.reloadSessions() }
                }
            }
        }
    }
}
