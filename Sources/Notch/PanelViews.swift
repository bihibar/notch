import NotchCore
import ServiceManagement
import SwiftUI

/// The Mac's resources in one line.
struct UsageRow: View {
    @ObservedObject var model: AppModel

    var body: some View {
        let usage = model.usage
        HStack(spacing: 0) {
            item("memorychip", usage.memory.map { Format.percent($0.fraction) }, "Memory",
                 usage.memory.map { "\(Format.memory($0.used)) of \(Format.memory($0.total))" })
            Spacer(minLength: 4)
            item("cpu", usage.cpu.map(Format.percent), "CPU", usage.cpu.map(Format.percent))
            Spacer(minLength: 4)
            item("internaldrive", usage.disk.map { Format.percent($0.fraction) }, "Disk",
                 usage.disk.map { "\(Format.disk($0.used)) of \(Format.disk($0.total))" })
            Spacer(minLength: 4)
            item("arrow.down", usage.download.map(Format.rate), "Network",
                 usage.download.map { "\(Format.rate($0)) down, \(Format.rate(usage.upload ?? 0)) up" })
            if let battery = usage.battery {
                Spacer(minLength: 4)
                item(battery.isPluggedIn ? "battery.100percent.bolt" : "battery.75percent", Format.percent(battery.fraction), "Battery",
                     Format.percent(battery.fraction) + (battery.isCharging ? ", charging" : ""))
            }
            Spacer(minLength: 4)
            Button { model.page = model.page == .settings ? .home : .settings } label: {
                Image(systemName: "gearshape.fill").frame(width: 24, height: 24).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(model.assistant.isOpen ? 0 : 1)
            .disabled(model.assistant.isOpen)
            .accessibilityLabel("Settings")
            .help("Settings")
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }

    private func item(_ symbol: String, _ value: String?, _ name: String, _ detail: String?) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol).imageScale(.small)
            Text(value ?? "–").monospacedDigit()
        }
        .fixedSize()
        .help("\(name): \(detail ?? "not known yet")")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue(detail ?? "Not known yet")
    }
}

/// Everything at a glance, above the field.
struct HomeView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var calls: CallsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(model.ringing) { timer in
                HStack {
                    Label("\(timer.label) is done", systemImage: "bell.fill").font(.headline)
                    Spacer()
                    Button("Stop") { model.dismissRinging() }.prominentGlassButton()
                }
            }
            CallSection(calls: calls)
            if let error = model.connectError {
                Label(error, systemImage: "exclamationmark.triangle.fill").font(.callout).symbolRenderingMode(.multicolor)
                    .fixedSize(horizontal: false, vertical: true)
            }
            let sessions = model.allSessions
            if !sessions.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(sessions.prefix(4)) { session in
                        Button { model.openChat(session) } label: { SessionRow(session: session).contentShape(Rectangle()) }
                            .buttonStyle(.plain)
                            .help("Open its chat")
                    }
                    if sessions.count > 4 { Text("\(sessions.count - 4) more").font(.caption).foregroundStyle(.secondary) }
                }
            }
            ForEach(model.timers) { TimerRow(timer: $0, cancel: model.cancel) }
            if !model.conductor.workspaces.isEmpty { recentWorkspaces }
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
                    Button("Stop") { calls.stop() }
                }
            case .writing:
                HStack(spacing: 10) {
                    WorkingDots().frame(width: 20).accessibilityHidden(true)
                    Text("Writing up the call").font(.headline)
                }
            }
            if let problem = calls.problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill").font(.callout).symbolRenderingMode(.multicolor)
                    .fixedSize(horizontal: false, vertical: true)
            }
            // The latest call stays at hand for the rest of the day.
            if let note = calls.ready ?? calls.notes.first.flatMap({ $0.name.hasPrefix(today) ? $0 : nil }) {
                HStack(spacing: 8) {
                    Image(systemName: "text.document").foregroundStyle(.secondary).frame(width: 20).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(note.title).font(.headline).lineLimit(1)
                        Text(calls.ready == nil ? "Call notes" : "Call notes are ready").font(.subheadline).foregroundStyle(.secondary)
                    }
                    Spacer()
                    CircleButton("Copy notes and transcript", symbol: "doc.on.doc") { calls.copy(note) }
                    Button("Open") { calls.open(note) }
                }
            }
        }
    }

    private var today: String {
        let day = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        return String(format: "%04d-%02d-%02d", day.year ?? 0, day.month ?? 0, day.day ?? 0)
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
    @ObservedObject var model: AppModel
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

private struct WorkspaceRow: View {
    let workspace: ConductorWorkspace
    let showsRepo: Bool
    let open: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: open) {
            HStack(spacing: 8) {
                Text(workspace.name).lineLimit(1)
                Spacer(minLength: 8)
                Text(showsRepo ? workspace.repo : age).font(.callout).foregroundStyle(.secondary).lineLimit(1)
            }
            .padding(.horizontal, 8)
            .frame(minHeight: 28)
            .background(.white.opacity(isHovered ? 0.12 : 0), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, -8)
        .onHover { isHovered = $0 }
        .help("Open in Conductor")
    }

    private var age: String {
        workspace.lastActivity.map { $0.formatted(.relative(presentation: .numeric, unitsStyle: .narrow)) } ?? ""
    }
}

/// One running session: its chat has been opened in its own app, and a message can go there from here.
struct ChatPage: View {
    @ObservedObject var model: AppModel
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
    @ObservedObject var model: AppModel
    @ObservedObject var calls: CallsModel
    @State private var opensAtLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            PageHeader(title: "Settings") { model.page = .home }
            row("Connect to Claude Code", "Shows what your sessions are doing.",
                Binding(get: { model.connectsClaude }, set: { model.setConnectsClaude($0) }))
            if let error = model.connectError { Text(error).font(.caption).foregroundStyle(.orange) }
            if #available(macOS 26.0, *) {
                row("Transcribe calls without asking", "Audio isn't kept. Transcripts go to Claude for notes.", $calls.isAutomatic)
            }
            row("Open at login", nil, Binding(get: { opensAtLogin }, set: { on in
                try? on ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
                opensAtLogin = SMAppService.mainApp.status == .enabled
            }))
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

private struct PageHeader: View {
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
