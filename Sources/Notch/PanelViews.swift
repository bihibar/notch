import NotchCore
import ServiceManagement
import SwiftUI

/// The Mac's resources in one line.
struct UsageRow: View {
    let model: AppModel

    var body: some View {
        let usage = model.usage
        HStack(spacing: 0) {
            item("memorychip", usage.memory.map { Format.percent($0.fraction) }, "Memory",
                 usage.memory.map { "\(Format.memory($0.used)) of \(Format.memory($0.total))" }, isLow: (usage.memory?.fraction ?? 0) > 0.95)
            Spacer(minLength: 4)
            item("cpu", usage.cpu.map(Format.percent), "CPU", usage.cpu.map(Format.percent))
            Spacer(minLength: 4)
            item("internaldrive", usage.disk.map { Format.percent($0.fraction) }, "Disk",
                 usage.disk.map { "\(Format.disk($0.used)) of \(Format.disk($0.total))" }, isLow: (usage.disk?.fraction ?? 0) > 0.95)
            Spacer(minLength: 4)
            item("arrow.down", usage.download.map(Format.rate), "Network",
                 usage.download.map { "\(Format.rate($0)) down, \(Format.rate(usage.upload ?? 0)) up" })
            if let battery = usage.battery {
                Spacer(minLength: 4)
                item(battery.isPluggedIn ? "battery.100percent.bolt" : "battery.75percent", Format.percent(battery.fraction), "Battery",
                     Format.percent(battery.fraction) + (battery.isCharging ? ", charging" : ""), isLow: battery.fraction <= 0.2 && !battery.isPluggedIn)
            }
            Spacer(minLength: 4)
            Button { model.page = .calls } label: {
                Image(systemName: "text.document.fill").frame(width: 24, height: 24).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Calls")
            .help("Past calls")
            Button { model.page = .settings } label: {
                Image(systemName: "gearshape.fill").frame(width: 24, height: 24).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Settings")
            .help("Settings")
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }

    private func item(_ symbol: String, _ value: String?, _ name: String, _ detail: String?, isLow: Bool = false) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol).imageScale(.small)
            Text(value ?? "–").monospacedDigit()
        }
        .fixedSize()
        .foregroundStyle(isLow ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
        .help("\(name): \(detail ?? "not known yet")")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue(detail ?? "Not known yet")
    }
}

/// Everything at a glance, above the field.
struct HomeView: View {
    let model: AppModel
    @ObservedObject var calls: CallsModel
    @State private var showsAll = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(model.ringing) { timer in
                HStack {
                    Label(timer.alarm == nil ? "\(timer.label) is done" : timer.label, systemImage: timer.alarm == nil ? "bell.fill" : "alarm.fill")
                        .font(.headline).lineLimit(1)
                    Spacer()
                    if timer.alarm != nil { Button("Snooze") { model.snooze(timer) }.glassButtons() }
                    Button("Stop") { model.dismissRinging() }.prominentGlassButton()
                }
            }
            CallSection(calls: calls, showLive: { model.page = .call }, read: model.read)
            MediaRow(media: model.media)
            if let error = model.connectError {
                Label(error, systemImage: "exclamationmark.triangle.fill").font(.callout).symbolRenderingMode(.multicolor)
                    .fixedSize(horizontal: false, vertical: true)
            }
            let sessions = model.allSessions, shown = showsAll ? 12 : sessions.count == 5 ? 5 : 4
            if !sessions.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Agents").font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(.bottom, 4)
                    ForEach(sessions.prefix(shown)) { session in
                        Button { model.openChat(session) } label: { SessionRow(session: session) }
                            .buttonStyle(RowButton())
                            .help("Open its chat")
                    }
                    if sessions.count > shown, !showsAll {
                        Button { showsAll = true } label: {
                            Text("\(sessions.count - shown) more").font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .buttonStyle(RowButton())
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .modifier(PanelSection())
            }
            if !model.timers.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(model.timers.prefix(3)) { TimerRow(timer: $0, cancel: model.cancel) }
                    if model.timers.count > 3 { Text("\(model.timers.count - 3) more timers and alarms").font(.caption).foregroundStyle(.secondary) }
                }
                .modifier(PanelSection())
            }
            if !model.conductor.workspaces.isEmpty { recentWorkspaces.modifier(PanelSection()) }
            AskButton(assistant: model.assistant)
        }
    }

    private var recentWorkspaces: some View {
        let recent = Conductor.grouped(model.conductor.workspaces).prefix(3).compactMap(\.workspaces.first)
        return VStack(alignment: .leading, spacing: 2) {
            Button { model.page = .conductor } label: {
                HStack(spacing: 4) {
                    Text("Conductor").font(.caption.weight(.semibold))
                    Spacer()
                    Text("All \(model.conductor.workspaces.count)").font(.caption)
                    Image(systemName: "chevron.right").font(.caption2.weight(.semibold))
                }
                .foregroundStyle(.secondary)
                .frame(minHeight: 22)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("All Conductor workspaces")
            ForEach(recent) { item in WorkspaceRow(workspace: item, showsRepo: true) { model.open(item) } }
        }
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
                        Label("On a call in \(app)", systemImage: "phone.fill").font(.headline)
                        Spacer()
                        if calls.isAsking { Button("Not now") { calls.decline() } }
                        Button("Transcribe") { calls.transcribe() }.prominentGlassButton()
                    }
                    if calls.isAsking {
                        Text("Let the others know first. Some places require everyone's consent.").font(.caption).foregroundStyle(.secondary)
                    }
                }
            case .transcribing(let app, let since):
                HStack(spacing: 8) {
                    Image(systemName: "record.circle").foregroundStyle(.red).accessibilityHidden(true)
                    Text("Transcribing \(app)").font(.headline).lineLimit(1)
                    Spacer()
                    TimelineView(.periodic(from: since, by: 1)) { context in
                        Text(Format.elapsed(context.date.timeIntervalSince(since))).monospacedDigit().foregroundStyle(.secondary)
                    }
                    CircleButton("Show the transcript", symbol: "text.bubble", action: showLive)
                    Button("Stop") { calls.stop() }
                }
            case .writing:
                Button(action: showLive) { ShimmerText("Writing up the call").frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle()) }
                    .buttonStyle(.plain)
                    .help("Show the transcript")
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
        VStack(alignment: .leading, spacing: 10) {
            PageHeader(title: "Conductor") { model.page = .home }
            FittedHeight(limit: 340) { ScrollView {
                VStack(alignment: .leading, spacing: 2) {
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
            }
            .scrollBounceBehavior(.basedOnSize) }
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

    var body: some View {
        // Its state keeps changing while the page is open.
        let session = model.allSessions.first { $0.id == chat.session.id } ?? chat.session
        VStack(alignment: .leading, spacing: 12) {
            PageHeader(title: session.name) { model.closeChat() }
            HStack(spacing: 10) {
                StateIcon(state: session.state).frame(width: 20)
                Text(session.detail).foregroundStyle(.secondary).lineLimit(2)
            }
            .font(.callout)
            if chat.host?.takesMessages == true {
                HStack(spacing: 6) {
                    TextField("Message \(session.name)", text: $model.reply, axis: .vertical)
                        .lineLimit(1...4)
                        .textFieldStyle(.plain)
                        .onSubmit { model.sendReply() }
                        .disabled(chat.state == .sending)
                        .padding(.leading, 10)
                    CircleButton("Send", symbol: "arrow.up", isProminent: !model.reply.isEmpty) { model.sendReply() }
                        .disabled(model.reply.isEmpty || chat.state == .sending)
                }
                .padding(5)
                .glassSurface(RoundedRectangle(cornerRadius: 20, style: .continuous))
            }
            Text(note).font(.caption).foregroundStyle(isFailed ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary)).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var isFailed: Bool { if case .failed = chat.state { return true } else { return false } }

    private var note: String {
        guard let host = chat.host else { return "Looking for its chat" }
        switch chat.state {
        case .ready: return host.takesMessages ? "Open in \(host.name). Messages go to that chat." : "Open in \(host.name)."
        case .sending: return "Sending to \(host.name)"
        case .sent: return "Sent."
        case .failed(let reason): return reason
        }
    }
}

struct SettingsPage: View {
    let model: AppModel
    @ObservedObject var calls: CallsModel
    let isShown: Bool
    @State private var readsAloud = UserDefaults.standard.bool(forKey: "readsAloud")
    @State private var hasClock = true
    @State private var opensAtLogin = AtLogin.last

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            PageHeader(title: "Settings") { model.page = .home }
            row("Connect to Claude Code", "Shows what your sessions are doing.",
                Binding(get: { model.connectsClaude }, set: { model.setConnectsClaude($0) }))
            if let error = model.connectError { Text(error).font(.caption).foregroundStyle(.orange) }
            if #available(macOS 26.0, *) {
                row("Transcribe calls without asking", "The recording is deleted once it's written down.", $calls.isAutomatic)
                row("Keep calls on this Mac", "Notes come from a smaller model instead of Claude, and are rougher.", $calls.staysHere)
                if !calls.isPrepared {
                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Tell voices apart in calls")
                            Text("Also hears names better. \(CallHelper.size), used only after a call.").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if calls.isPreparing { ProgressView().controlSize(.small).accessibilityLabel("Downloading") } else { Button("Download") { calls.prepare() } }
                    }
                }
            }
            if #available(macOS 26.0, *) {
                row("Read answers aloud", "While you talk to it. They're always shown as text.",
                    Binding(get: { readsAloud }, set: { model.assistant.readsAloud = $0; readsAloud = $0 }))
            }
            row("Open at login", nil, Binding(get: { opensAtLogin }, set: { on in
                try? on ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
                AtLogin.last = SMAppService.mainApp.status == .enabled
                opensAtLogin = AtLogin.last
            }))
            .task(id: isShown) { if isShown { opensAtLogin = await AtLogin.look() } }
            if !hasClock {
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Use Clock for timers and alarms")
                        Text("Add two shortcuts, once.").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Add") { ClockApp.offer() }
                }
            }
            HStack {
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

    private func row(_ title: String, _ detail: String?, _ isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                if let detail { Text(detail).font(.caption).foregroundStyle(.secondary) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .toggleStyle(.switch)
    }
}

struct PageHeader: View {
    let title: String
    let back: () -> Void

    var body: some View {
        HStack {
            CircleButton("Back", symbol: "chevron.left", action: back)
            Spacer()
        }
        .overlay { Text(title).font(.headline).accessibilityAddTraits(.isHeader) }
    }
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
