import NotchCore
import ServiceManagement
import SwiftUI

/// The way to everything that isn't on the front page.
private struct HomeFooter: View {
    let model: AppModel

    var body: some View {
        HStack(spacing: 8) {
            Button { withAnimation(.smooth(duration: 0.25)) { model.showsMore.toggle() } } label: {
                HStack(spacing: 6) {
                    Text(model.showsMore ? "Less" : "More")
                    Image(systemName: "chevron.down").font(.caption.weight(.semibold)).rotationEffect(.degrees(model.showsMore ? 180 : 0))
                    if !model.showsMore, let warning { Label(warning, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).padding(.leading, 4) }
                }
                .font(.callout.weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.leading, PanelSection.padding)
                .frame(minHeight: 32)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(model.showsMore ? "Expanded" : "Collapsed")
            Spacer()
            if !model.conductor.workspaces.isEmpty { CircleButton("Conductor workspaces", symbol: "square.stack.3d.up.fill", size: 32) { model.page = .conductor } }
            CircleButton("Past calls", symbol: "text.document.fill", size: 32) { model.page = .calls }
            CircleButton("Settings", symbol: "gearshape.fill", size: 32) { model.page = .settings }
        }
    }

    /// Folded away doesn't mean unnoticed.
    private var warning: String? {
        if (model.usage.memory?.fraction ?? 0) > 0.95 { return "Memory almost full" }
        if (model.usage.disk?.fraction ?? 0) > 0.95 { return "Disk almost full" }
        return nil
    }
}

/// The Mac's resources in one row, each under its name. The amounts are in the tooltips.
private struct UsageSection: View {
    let model: AppModel

    var body: some View {
        let usage = model.usage
        HStack(spacing: 8) {
            item("Memory", usage.memory.map { Format.percent($0.fraction) }, usage.memory.map { "\(Format.memory($0.used)) of \(Format.memory($0.total))" },
                 isLow: (usage.memory?.fraction ?? 0) > 0.95)
            item("CPU", usage.cpu.map(Format.percent), nil)
            item("Disk", usage.disk.map { Format.percent($0.fraction) }, usage.disk.map { "\(Format.disk($0.used)) of \(Format.disk($0.total))" },
                 isLow: (usage.disk?.fraction ?? 0) > 0.95)
            item("Network", usage.download.map(Format.rate), usage.upload.map { "\(Format.rate($0)) up" })
        }
        .modifier(PanelSection())
    }

    private func item(_ name: String, _ value: String?, _ detail: String?, isLow: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(name).font(.subheadline).foregroundStyle(.secondary)
            Text(value ?? "–").font(.headline).monospacedDigit().foregroundStyle(isLow ? .orange : .primary)
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .help(detail ?? name)
        .accessibilityElement(children: .combine)
        .accessibilityValue(detail ?? "")
    }
}

/// What matters now, and a way to the rest.
struct HomeView: View {
    let model: AppModel
    @ObservedObject var calls: CallsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(model.ringing) { timer in
                HStack(spacing: 8) {
                    Image(systemName: timer.alarm == nil ? "bell.fill" : "alarm.fill").foregroundStyle(.orange).frame(width: 20).accessibilityHidden(true)
                    Text(timer.alarm == nil ? "\(timer.label) is done" : timer.label).font(.headline).lineLimit(1)
                    Spacer()
                    if timer.alarm != nil { Button("Snooze") { model.snooze(timer) } }
                    Button("Stop") { model.dismissRinging() }.prominentGlassButton()
                }
                .modifier(PanelSection())
            }
            // Left out while there's nothing to say, or the empty space around it stays.
            if calls.hasNews { CallSection(calls: calls, showLive: { model.page = .call }, read: model.read).modifier(PanelSection()) }
            if model.media.isShown { MediaRow(media: model.media) }
            if let error = model.connectError {
                Label(error, systemImage: "exclamationmark.triangle.fill").font(.callout).symbolRenderingMode(.multicolor)
                    .fixedSize(horizontal: false, vertical: true)
            }
            let agents = Array(model.activeSessions.prefix(3))
            if !agents.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    SectionTitle("Agents").padding(.bottom, 4)
                    ForEach(agents) { session in open(session) { SessionRow(session: session) } }
                }
                .modifier(PanelSection())
            }
            if let timer = model.timers.first { TimerRow(timer: timer, cancel: model.cancel).modifier(PanelSection()) }
            AskButton(assistant: model.assistant)
            // Stays where it is, and the rest unfolds below it.
            HomeFooter(model: model)
            if model.showsMore { more(than: agents).transition(.opacity) }
        }
    }

    @ViewBuilder private func more(than agents: [AgentSession]) -> some View {
        let others = model.allSessions.filter { session in !agents.contains { $0.id == session.id } }.prefix(6)
        if !others.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                SectionTitle("Other agents").padding(.bottom, 4)
                ForEach(others) { session in
                    open(session) { if session.state == .idle { IdleSessionRow(session: session) } else { SessionRow(session: session) } }
                }
            }
            .modifier(PanelSection())
        }
        let timers = model.timers.dropFirst().prefix(5)
        if !timers.isEmpty {
            VStack(alignment: .leading, spacing: 4) { ForEach(timers) { TimerRow(timer: $0, cancel: model.cancel) } }.modifier(PanelSection())
        }
        UsageSection(model: model)
    }

    private func open(_ session: AgentSession, @ViewBuilder label: () -> some View) -> some View {
        Button { model.openChat(session) } label: { label() }
            .buttonStyle(RowButton())
            .help("Open its chat")
    }
}

private struct CallSection: View {
    @ObservedObject var calls: CallsModel
    let showLive: () -> Void
    let read: (CallsModel.Note) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch calls.phase {
            case .none: EmptyView()
            case .detected(let app):
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Label("\(app) call", systemImage: "phone.fill").font(.headline).lineLimit(1)
                        Spacer()
                        if calls.isAsking { Button("Not now") { calls.decline() } }
                        Button("Transcribe") { calls.transcribe() }.prominentGlassButton()
                    }
                    if calls.isAsking {
                        Text("Let the others know first. Some places require it.").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            case .transcribing(let app, let since):
                HStack(spacing: 8) {
                    Text("Transcribing \(app)").font(.headline).lineLimit(1)
                    Spacer()
                    TimelineView(.periodic(from: since, by: 1)) { context in
                        Text(Format.elapsed(context.date.timeIntervalSince(since))).monospacedDigit().foregroundStyle(.secondary)
                    }
                    CircleButton("Show the transcript", symbol: "text.bubble", action: showLive)
                    Button("Stop") { calls.stop() }
                }
            case .writing:
                HStack(spacing: 10) {
                    StepRing(step: calls.step).frame(width: 16, height: 16)
                    VStack(alignment: .leading, spacing: 1) {
                        ShimmerText(calls.step.label).id(calls.step)
                        Text(calls.step == .saving ? "The transcript is next" : "The transcript is ready").font(.subheadline).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if calls.step != .saving, let note = calls.notes.first { Button("Read") { read(note) } }
                }
            }
            if let problem = calls.problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill").font(.callout).symbolRenderingMode(.multicolor)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let note = calls.latest {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(note.title).font(.headline).lineLimit(1)
                        Text(calls.ready == nil ? "Call notes" : "Call notes are ready").font(.subheadline).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Read") { read(note) }
                    CircleButton("Remove from here", symbol: "xmark") { calls.dismiss(note) }
                }
            }
        }
    }
}

/// Every workspace, by repository.
/// As tall as its content, up to a limit. Known in one pass: measuring first and resizing after made the panel jump.
struct FittedHeight: Layout {
    var limit: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let size = subviews.first?.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil)) ?? .zero
        return CGSize(width: proposal.width ?? size.width, height: min(size.height, limit))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

struct ConductorPage: View {
    let model: AppModel
    @State private var openRepo: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            PageHeader(title: "Conductor") { model.page = .home }
            FittedHeight(limit: 360) { ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Conductor.grouped(model.conductor.workspaces), id: \.repo) { group in
                        let isOpen = openRepo == group.repo
                        HStack(spacing: 6) {
                            Button { openRepo = isOpen ? nil : group.repo } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).rotationEffect(.degrees(isOpen ? 90 : 0))
                                        .foregroundStyle(.secondary).frame(width: 12)
                                    Text(group.repo).font(.body.weight(.medium)).lineLimit(1)
                                    Spacer()
                                    Text("\(group.workspaces.count)").font(.callout).monospacedDigit().foregroundStyle(.secondary)
                                }
                                .frame(minHeight: 30)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityValue(isOpen ? "Expanded" : "Collapsed")
                            CircleButton("New workspace in \(group.repo)", symbol: "plus") { model.newTask(in: group.workspaces[0]) }
                        }
                        if isOpen {
                            ForEach(group.workspaces) { item in
                                WorkspaceRow(workspace: item, showsRepo: false) { model.open(item) }.padding(.leading, 14)
                            }
                        }
                    }
                }
                .modifier(PanelSection(vertical: 8))
            }
            .scrollIndicators(.never)
            .scrollBounceBehavior(.basedOnSize) }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }
}

/// A row that lights up under the pointer, so it's clear it can be clicked.
struct RowButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Row(configuration: configuration) }

    private struct Row: View {
        let configuration: Configuration
        @State private var isHovered = false

        var body: some View {
            configuration.label
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(.white.opacity(configuration.isPressed ? 0.18 : isHovered ? 0.1 : 0), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .contentShape(Rectangle())
                .padding(.horizontal, -8)
                .onHover { isHovered = $0 }
        }
    }
}

private struct WorkspaceRow: View {
    let workspace: ConductorWorkspace
    let showsRepo: Bool
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 8) {
                Text(workspace.name).lineLimit(1)
                Spacer(minLength: 8)
                Text(showsRepo ? workspace.repo : age).font(.callout).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(minHeight: 18)
        }
        .buttonStyle(RowButton())
        .help("Open in Conductor")
    }

    private var age: String {
        workspace.lastActivity.map { $0.formatted(.relative(presentation: .numeric, unitsStyle: .narrow)) } ?? ""
    }
}

/// One running session: its chat has been opened in its own app, and a message can go there from here.
struct ChatPage: View {
    @Bindable var model: AppModel
    let chat: AppModel.Chat
    private static func styled(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
    }

    var body: some View {
        // Its state keeps changing while the page is open.
        let session = model.allSessions.first { $0.id == chat.session.id } ?? chat.session
        VStack(alignment: .leading, spacing: 12) {
            PageHeader(title: session.name, subtitle: session.detail, back: model.closeChat) {
                if let host = chat.host { CircleButton("Open in \(host.name)", symbol: "arrow.up.right") { model.showChat() } }
            }
            // What it said last is what there is to answer. While it works on something else, that's old news.
            if let message = chat.message, session.state != .working {
                FittedHeight(limit: 190) { ScrollView {
                    Text(Self.styled(message)).font(.body).lineSpacing(2).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, PanelSection.padding)
                }
                .defaultScrollAnchor(.bottom)
                .scrollBounceBehavior(.basedOnSize)
                .scrollIndicators(.never) }
            }
            // There while its app is still being looked for, or the panel would grow once it's found.
            if chat.host?.takesMessages != false {
                HStack(spacing: 6) {
                    TextField("Message \(session.name)", text: $model.reply, axis: .vertical)
                        .lineLimit(1...4)
                        .textFieldStyle(.plain)
                        .onSubmit { model.sendReply() }
                        .disabled(chat.host == nil || chat.state == .sending)
                        .padding(.leading, PanelSection.padding - 5)
                    CircleButton("Send", symbol: "arrow.up", isProminent: !model.reply.isEmpty) { model.sendReply() }
                        .disabled(chat.host == nil || model.reply.isEmpty || chat.state == .sending)
                }
                .padding(5)
                .glassSurface(RoundedRectangle(cornerRadius: 20, style: .continuous))
            }
            Text(note).font(.subheadline).foregroundStyle(isFailed ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary)).fixedSize(horizontal: false, vertical: true)
                .multilineTextAlignment(.center).frame(maxWidth: .infinity)
        }
    }

    private var isFailed: Bool { if case .failed = chat.state { return true } else { return false } }

    private var note: String {
        guard let host = chat.host else { return "Looking for its chat" }
        switch chat.state {
        // Once sent, the empty field and the agent getting to work say so.
        case .ready, .sent: return host.takesMessages ? "Goes to its chat in \(host.name)." : "Answer it in \(host.name)."
        case .sending: return "Sending to \(host.name)"
        case .failed(let reason): return reason
        }
    }
}

struct SettingsPage: View {
    let model: AppModel
    @ObservedObject var calls: CallsModel
    let isShown: Bool
    @State private var readsAloud = UserDefaults.standard.bool(forKey: "readsAloud")
    /// As it was last time, since looking takes a moment.
    @AppStorage("hasClockShortcuts") private var hasClock = true
    @State private var opensAtLogin = AtLogin.last

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            PageHeader(title: "Settings") { model.page = .home }
            group("General") {
                row("Open at login", nil, Binding(get: { opensAtLogin }, set: { on in
                    try? on ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
                    AtLogin.last = SMAppService.mainApp.status == .enabled
                    opensAtLogin = AtLogin.last
                }))
                .task(id: isShown) { if isShown { opensAtLogin = await AtLogin.look() } }
                Divider()
                row("Connect to Claude Code", "Shows what your sessions are doing.",
                    Binding(get: { model.connectsClaude }, set: { model.setConnectsClaude($0) }))
                if let error = model.connectError { Text(error).font(.subheadline).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
                if #available(macOS 26.0, *) {
                    Divider()
                    row("Read answers aloud", "Only while you talk to it.",
                        Binding(get: { readsAloud }, set: { model.assistant.readsAloud = $0; readsAloud = $0 }))
                }
                if !hasClock {
                    Divider()
                    action("Use Clock for timers and alarms", "Add two shortcuts, once.") { Button("Add") { ClockApp.offer() } }
                }
            }
            if #available(macOS 26.0, *) {
                group("Calls") {
                    row("Transcribe without asking", "The recording is deleted afterwards.", $calls.isAutomatic)
                    Divider()
                    row("Keep calls on this Mac", "Notes are rougher without Claude.", $calls.staysHere)
                    if !calls.isPrepared {
                        Divider()
                        action("Tell voices apart", "Also hears names better. \(CallHelper.size).") {
                            if calls.isPreparing { ProgressView().controlSize(.small).accessibilityLabel("Downloading") } else { Button("Download") { calls.prepare() } }
                        }
                    }
                }
            }
            HStack(spacing: 8) {
                Button("Call notes") {
                    try? FileManager.default.createDirectory(at: calls.directory, withIntermediateDirectories: true)
                    NSWorkspace.shared.open(calls.directory)
                }
                Button("Memory") {
                    _ = try? FileManager.default.createDirectory(at: model.memory.directory, withIntermediateDirectories: true)
                    model.memory.showInFinder()
                }
                Spacer()
                Button("Quit Notch") { NSApp.terminate(nil) }
            }
        }
        // Again when the user comes back from adding them.
        .task(id: isShown) {
            while isShown, !Task.isCancelled {
                hasClock = await ClockApp.added().count == ClockApp.Shortcut.allCases.count
                if hasClock { return }
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    private func group(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionTitle(title).padding(.leading, PanelSection.padding)
            VStack(alignment: .leading, spacing: 8, content: content).modifier(PanelSection())
        }
    }

    private func label(_ title: String, _ detail: String?) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
            if let detail { Text(detail).font(.subheadline).foregroundStyle(.secondary) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row(_ title: String, _ detail: String?, _ isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) { label(title, detail) }.toggleStyle(.switch)
    }

    private func action(_ title: String, _ detail: String?, @ViewBuilder control: () -> some View) -> some View {
        HStack { label(title, detail); control() }
    }
}

/// The same on every page: the way back, what it is, and what can be done with it.
struct PageHeader<Actions: View>: View {
    let title: String
    var subtitle: String?
    let back: () -> Void
    @ViewBuilder var actions: () -> Actions

    var body: some View {
        HStack(spacing: 8) {
            CircleButton("Back", symbol: "chevron.left", action: back)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.headline).help(title).accessibilityAddTraits(.isHeader)
                if let subtitle, !subtitle.isEmpty { Text(subtitle).font(.subheadline).foregroundStyle(.secondary) }
            }
            .lineLimit(1)
            Spacer(minLength: 8)
            actions()
        }
        .frame(minHeight: 28)
    }
}

extension PageHeader where Actions == EmptyView {
    init(title: String, back: @escaping () -> Void) { self.init(title: title, back: back) { EmptyView() } }
}

/// Asking takes long enough to feel, so the last answer is shown until the new one is in.
@MainActor
private enum AtLogin {
    static var last = true

    static func look() async -> Bool {
        last = await Task.detached { SMAppService.mainApp.status == .enabled }.value
        return last
    }
}
