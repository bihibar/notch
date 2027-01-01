import NotchCore
import ServiceManagement
import SwiftUI

/// The panel's two columns. Whatever is on the left starts where the field's text does, and symbols on the right are centered on its microphone.
enum PanelColumns {
    static let inset = PanelSection.padding
    /// From the field's edge to the middle of the microphone, and to the middle of a symbol on the left.
    static let symbol: CGFloat = 19
    static let picture: CGFloat = 26
    /// Between a picture and the words beside it.
    static let gap: CGFloat = 10
    /// Where those words start.
    static let text = inset + picture + gap
    /// As tall as a line of the front page.
    static let row: CGFloat = 44
    /// Buttons reach as far as the microphone's circle.
    static let button: CGFloat = 5
}

/// Everything on the front page is a line like this: a picture, what it is, and where.
struct ListRow<Picture: View, Trailing: View>: View {
    let title: String
    let detail: String
    @ViewBuilder let picture: () -> Picture
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        HStack(spacing: PanelColumns.gap) {
            picture().frame(width: PanelColumns.picture, height: PanelColumns.picture)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.body.weight(.medium))
                if !detail.isEmpty { Text(detail).font(.subheadline).foregroundStyle(.secondary) }
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            // The words give way, never the buttons.
            trailing().fixedSize()
        }
        .padding(.horizontal, PanelColumns.inset)
        .frame(height: PanelColumns.row)
        .contentShape(Rectangle())
    }
}

/// A symbol as big as the apps' icons.
struct RowSymbol: View {
    let name: String
    var color = Color.primary

    var body: some View {
        Image(systemName: name).font(.system(size: 13, weight: .medium)).foregroundStyle(color)
            .frame(width: PanelColumns.picture, height: PanelColumns.picture).background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 6, style: .continuous)).accessibilityHidden(true)
    }
}

/// An app's own icon, small. Drawn once: the originals are up to a thousand points wide.
@MainActor
enum AppIcon {
    private static var known: [String: NSImage] = [:]

    static func image(_ path: String) -> NSImage {
        if let image = known[path] { return image }
        let icon = NSWorkspace.shared.icon(forFile: path), side = 128, small = 64
        guard let whole = bitmap(side, { icon.draw(in: $0) }) else { return icon }
        // Icons have a margin for their shadow, not all the same. Without it they line up with everything else.
        var left = side, right = -1, top = side, bottom = -1
        guard let pixels = whole.bitmapData else { return icon }
        // Straight from memory: asking for each color by itself takes a hundred times longer, with the panel waiting.
        for y in 0..<side { for x in 0..<side where pixels[y * whole.bytesPerRow + x * 4 + 3] > 153 { left = min(left, x); right = max(right, x); top = min(top, y); bottom = max(bottom, y) } }
        guard right > left, bottom > top else { return icon }
        let size = CGFloat(max(right - left, bottom - top) + 1)
        let from = NSRect(x: CGFloat(left + right + 1) / 2 - size / 2, y: CGFloat(side) - CGFloat(top + bottom + 1) / 2 - size / 2, width: size, height: size)
        let image = NSImage(size: NSSize(width: 32, height: 32))
        if let result = bitmap(small, { whole.draw(in: $0, from: from, operation: .copy, fraction: 1, respectFlipped: false, hints: nil) }) { image.addRepresentation(result) }
        known[path] = image
        return image
    }

    private static func bitmap(_ side: Int, _ draw: (NSRect) -> Void) -> NSBitmapImageRep? {
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0), let context = NSGraphicsContext(bitmapImageRep: bitmap) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = context
        context.imageInterpolation = .high
        draw(NSRect(x: 0, y: 0, width: side, height: side))
        return bitmap
    }
}

/// An agent: which project, in which app, and how it's doing, all in words.
struct AgentRow: View {
    let session: AgentSession

    var body: some View {
        ListRow(title: session.name, detail: session.label) {
            if let path = session.place?.path { Image(nsImage: AppIcon.image(path)).resizable().interpolation(.high).accessibilityHidden(true) } else { RowSymbol(name: "terminal") }
        } trailing: {
            Melting(session.state, alignment: .trailing, scale: 1) {
                HStack(spacing: 6) {
                    if session.state == .working {
                        ShimmerText(session.stateName, font: .preferredFont(forTextStyle: .callout))
                    } else {
                        Text(session.stateName).font(.callout).foregroundStyle(session.state == .needsYou ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                        if session.state != .idle { StateIcon(state: session.state).frame(width: 14).accessibilityHidden(true) }
                    }
                }
                .frame(height: PanelColumns.picture)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// What's going on now, and a way to the rest.
struct HomeView: View {
    let model: AppModel
    @ObservedObject var calls: CallsModel
    /// More than this and the rest are behind a button.
    static let agentLimit = 3

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(model.ringing) { timer in
                ListRow(title: timer.alarm == nil ? "\(timer.label) is done" : timer.label, detail: timer.alarm == nil ? "Timer" : "Alarm") {
                    RowSymbol(name: timer.alarm == nil ? "bell.fill" : "alarm.fill", color: .orange)
                } trailing: {
                    HStack(spacing: 8) {
                        if timer.alarm != nil { Button("Snooze") { model.snooze(timer) } }
                        Button("Stop") { model.dismissRinging() }.prominentGlassButton()
                    }
                    .modifier(RowButtons())
                }
            }
            .melts()
            if calls.hasNews { CallSection(calls: calls, showLive: { model.page = .call }, read: model.read).melts() }
            if model.ai.isMissing {
                ListRow(title: "Connect an AI", detail: "Claude or ChatGPT") { RowSymbol(name: "sparkles") } trailing: {
                    Button("Connect") { model.page = .settings }.prominentGlassButton().modifier(RowButtons())
                }
                .melts()
            }
            if let error = model.connectError { Problem(text: error).melts() }
            // Still there after the notice has gone.
            if let notice = model.dictation.notice, notice.hasWords {
                ListRow(title: notice.text, detail: "Dictated") { RowSymbol(name: "text.quote") } trailing: {
                    HStack(spacing: 8) {
                        CopyButton { model.dictation.copy() }
                        CircleButton("Close", symbol: "xmark", size: 24) { model.dictation.close() }
                    }
                    .modifier(RowButtons())
                }
                .melts()
            }
            agents
            ForEach(model.media.rows) { MediaRow(row: $0, media: model.media) }.melts()
            ForEach(model.timers.prefix(3)) { TimerRow(timer: $0, cancel: model.cancel) }.melts()
            AskButton(assistant: model.assistant).padding(.top, 8)
            footer.padding(.top, 10)
        }
        .animation(Melt.pace, value: lines)
    }

    /// Which lines there are, whatever they say.
    private var lines: [String] {
        let all = model.allSessions, shown = all.prefix(Self.agentLimit).map(\.id)
        return model.ringing.map { "ringing \($0.id)" } + [calls.hasNews ? "call" : "", calls.problem ?? "", calls.latest?.id ?? "", model.ai.isMissing ? "ai" : "", model.connectError ?? "",
                                                           model.dictation.notice?.hasWords == true ? "dictated" : ""]
            + shown + [all.count > Self.agentLimit ? "more" : ""] + model.media.rows.map { "media \($0.id)" } + model.timers.prefix(3).map { "timer \($0.id)" }
    }

    @ViewBuilder private var agents: some View {
        let all = model.allSessions, shown = model.showsMore ? Array(all.prefix(9)) : Array(all.prefix(Self.agentLimit)), hidden = all.count - Self.agentLimit
        ForEach(shown) { session in
            Button { model.openChat(session) } label: { AgentRow(session: session) }.buttonStyle(ListButton()).help(session.detail)
        }
        .melts()
        if hidden > 0 {
            Button { withAnimation(.smooth(duration: 0.25)) { model.showsMore.toggle() } } label: {
                Text(model.showsMore ? "Show less" : "\(hidden) more").font(.callout).foregroundStyle(.secondary)
                    // Under the names.
                    .padding(.leading, PanelColumns.text)
                    .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
            }
            .buttonStyle(ListButton())
            .accessibilityLabel(model.showsMore ? "Show fewer agents" : "Show \(hidden) more agents")
            .melts()
        }
    }

    private var footer: some View {
        HStack(spacing: 18) {
            LinkButton("Calls") { model.page = .calls }
            if let app = model.appButton { LinkButton(app.name) { model.open(app) } }
            Spacer()
            LinkButton("Settings") { model.page = .settings }
        }
        .padding(.horizontal, PanelColumns.inset)
    }
}

/// Words that had nowhere to go, with a way to take them along.
struct DictationNotice: View {
    let notice: Dictation.Notice
    let dictation: Dictation

    var body: some View {
        VStack(spacing: 12) {
            if !notice.reason.isEmpty { Text(notice.reason).font(.callout).foregroundStyle(.secondary) }
            Text(notice.text).font(.body.weight(.medium)).lineSpacing(2).lineLimit(5).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            if notice.hasWords {
                HStack(spacing: 8) {
                    WideButton("Close") { dictation.close() }
                    WideButton("Copy", done: "Copied", isMain: true) {
                        dictation.copy()
                        // Seen, and then out of the way.
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { dictation.close() }
                    }
                }
                .padding(.top, 4)
            }
        }
        .padding(.top, 14)
        .padding(.horizontal, PanelColumns.button)
        .frame(maxWidth: .infinity)
    }
}

/// Half the panel wide. Says so once it's done.
struct WideButton: View {
    let title: String
    let done: String?
    let isMain: Bool
    let action: () -> Void
    @State private var isDone = false

    init(_ title: String, done: String? = nil, isMain: Bool = false, action: @escaping () -> Void) {
        (self.title, self.done, self.isMain, self.action) = (title, done, isMain, action)
    }

    var body: some View {
        Button {
            isDone = done != nil
            action()
        } label: {
            Melting(isDone, scale: 1) { Text(isDone ? done ?? title : title) }.font(.body.weight(.semibold)).lineLimit(1).frame(maxWidth: .infinity).frame(height: 34)
                .foregroundStyle(isMain ? .black : .white).background(.white.opacity(isMain ? 0.94 : 0.14), in: Capsule()).contentShape(Capsule())
        }
        .buttonStyle(PressedButton())
    }
}

struct PressedButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed ? 0.97 : 1).animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// Something that went wrong, in words.
private struct Problem: View {
    let text: String

    var body: some View {
        Label(text, systemImage: "exclamationmark.triangle.fill").font(.callout).symbolRenderingMode(.multicolor)
            .fixedSize(horizontal: false, vertical: true).padding(.horizontal, PanelColumns.inset).padding(.vertical, 8)
    }
}

/// Buttons at the end of a line, out to where the microphone's circle ends.
struct RowButtons: ViewModifier {
    func body(content: Content) -> some View { content.padding(.trailing, PanelColumns.button - PanelColumns.inset) }
}

/// A line that can be clicked, lit up from one edge of the field to the other.
struct ListButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Line(configuration: configuration) }

    private struct Line: View {
        let configuration: Configuration
        @State private var isHovered = false

        var body: some View {
            configuration.label
                .background(.white.opacity(configuration.isPressed ? 0.16 : isHovered ? 0.08 : 0), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .animation(.easeOut(duration: 0.12), value: isHovered)
                .contentShape(Rectangle())
                .onHover { isHovered = $0 }
        }
    }
}

/// An app with agents: whether they're shown, and whether it has the button on the front page.
private struct AppChoiceRow: View {
    let app: AgentPlace
    let model: AppModel

    var body: some View {
        let isPinned = model.appButton?.name == app.name
        HStack(spacing: 10) {
            if let path = app.path { Image(nsImage: AppIcon.image(path)).resizable().interpolation(.high).frame(width: 20, height: 20).accessibilityHidden(true) }
            Text(app.name).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            Button { model.pin(app) } label: {
                Melting(isPinned) { Image(systemName: isPinned ? "pin.fill" : "pin").font(.system(size: 12, weight: .medium)).foregroundStyle(isPinned ? .primary : .tertiary) }
                    .frame(width: 24, height: 24).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(isPinned ? "Remove its button from the front page" : "Give it the button on the front page")
            .accessibilityLabel("Pin \(app.name)")
            .accessibilityAddTraits(isPinned ? .isSelected : [])
            Toggle(app.name, isOn: Binding(get: { !model.apps.hidden.contains(app.name) }, set: { model.show(app, $0) })).labelsHidden().toggleStyle(.switch)
        }
        .frame(minHeight: 24)
    }
}

/// A word that leads somewhere.
struct LinkButton: View {
    let title: String
    let action: () -> Void
    @State private var isHovered = false

    init(_ title: String, action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(title).font(.callout).foregroundStyle(isHovered ? .primary : .secondary).animation(.easeOut(duration: 0.12), value: isHovered).frame(minHeight: 24).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

/// Says that it worked, right where it was pressed.
struct CopyButton: View {
    let copy: () -> Void
    @State private var copied = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button {
            copy()
            copied += 1
        } label: {
            // As wide as the longer of the two, so nothing beside it moves.
            ZStack {
                Text("Copied").foregroundStyle(.green).blur(radius: copied > 0 || reduceMotion ? 0 : 4).opacity(copied > 0 ? 1 : 0)
                Text("Copy").blur(radius: copied > 0 && !reduceMotion ? 4 : 0).opacity(copied > 0 ? 0 : 1)
            }
        }
        .animation(Melt.pace, value: copied > 0)
        .accessibilityLabel(copied > 0 ? "Copied" : "Copy")
        .task(id: copied) {
            guard copied > 0 else { return }
            try? await Task.sleep(for: .seconds(1.6))
            if !Task.isCancelled { copied = 0 }
        }
    }
}

/// Text fades out at an edge it goes on behind, instead of being cut through.
struct FadedEdge: ViewModifier {
    var height: CGFloat = 20

    func body(content: Content) -> some View {
        content.mask { VStack(spacing: 0) { Color.black; LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: height) } }
    }
}

private struct CallSection: View {
    @ObservedObject var calls: CallsModel
    let showLive: () -> Void
    let read: (CallsModel.Note) -> Void

    private var kind: String {
        switch calls.phase {
        case .none: return ""
        case .detected: return "detected"
        case .transcribing: return "transcribing"
        case .writing: return "writing"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // At once when it goes away, so what comes after it moves up only once.
            Melting(kind, isAnimated: !kind.isEmpty, scale: 1) {
                switch calls.phase {
                case .none: EmptyView()
                case .detected(let app):
                    ListRow(title: "\(app) call", detail: calls.isAsking ? "Tell the others first" : "Not transcribed") { RowSymbol(name: "phone.fill", color: .green) } trailing: {
                        HStack(spacing: 8) {
                            if calls.isAsking { Button("Not now") { calls.decline() } }
                            Button("Transcribe") { calls.transcribe() }.prominentGlassButton()
                        }
                        .modifier(RowButtons())
                    }
                case .transcribing(let app, let since):
                    HStack(spacing: 0) {
                        Button(action: showLive) {
                            ListRow(title: "\(app) call", detail: "Transcribing") { RowSymbol(name: "record.circle", color: .red) } trailing: {
                                TimelineView(.periodic(from: since, by: 1)) { context in
                                    Text(Format.elapsed(context.date.timeIntervalSince(since))).font(.callout).monospacedDigit().foregroundStyle(.secondary)
                                }
                            }
                        }
                        .buttonStyle(ListButton())
                        .help("Show the transcript")
                        Button("Stop") { calls.stop() }.padding(.trailing, PanelColumns.button)
                    }
                case .writing:
                    HStack(spacing: PanelColumns.gap) {
                        StepRing(step: calls.step).frame(width: 16, height: 16).frame(width: PanelColumns.picture, height: PanelColumns.picture)
                        VStack(alignment: .leading, spacing: 1) {
                            ShimmerText(calls.step.label).id(calls.step)
                            Text(calls.step == .saving ? "The transcript is next" : "The transcript is ready").font(.subheadline).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if calls.step != .saving, let note = calls.notes.first { Button("Read") { read(note) }.modifier(RowButtons()) }
                    }
                    .padding(.horizontal, PanelColumns.inset)
                    .frame(height: PanelColumns.row)
                }
            }
            if let problem = calls.problem { Problem(text: problem).melts() }
            if let note = calls.latest {
                Button { read(note) } label: { ListRow(title: note.title, detail: "Call notes are ready") { RowSymbol(name: "text.document.fill") } trailing: { Text("Read").font(.callout).foregroundStyle(.secondary) } }
                    .buttonStyle(ListButton())
                    .melts()
            }
        }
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
                                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).rotationEffect(.degrees(isOpen ? 90 : 0)).animation(Melt.pace, value: isOpen)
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
                            .melts()
                        }
                    }
                }
                .modifier(PanelSection(vertical: PanelSection.padding - 1))
                .animation(Melt.pace, value: openRepo)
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
                .animation(.easeOut(duration: 0.12), value: isHovered)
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
    private static let app = URL(string: "notch://app")!

    /// The answer, and at its end the way to where it was given.
    private func answer(_ message: String) -> AttributedString {
        let brief = ChatLog.brief(message)
        var text = (try? AttributedString(markdown: brief.text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(brief.text)
        guard let host = chat.host else { return text }
        var link = AttributedString(brief.isCut ? "Read the rest in \(host.name)" : "Open in \(host.name)")
        link.link = Self.app
        link.foregroundColor = brief.isCut ? .white : .secondary
        link.underlineStyle = .single
        // Half a line apart from a whole answer.
        var gap = AttributedString("\n\n")
        gap.font = .system(size: 7)
        text += (brief.isCut ? AttributedString(" … ") : gap) + link
        return text
    }

    var body: some View {
        // Its state keeps changing while the page is open.
        let session = model.allSessions.first { $0.id == chat.session.id } ?? chat.session
        VStack(alignment: .leading, spacing: 16) {
            PageHeader(title: session.name, subtitle: session.label, back: model.closeChat) {
                if chat.message == nil, let host = chat.host { Button("Open") { model.showChat() }.help("Open it in \(host.name)") }
            }
            if let message = chat.message {
                // From the top again when it says something new.
                FittedHeight(limit: 320) { Melting(message, alignment: .topLeading, scale: 1) { ScrollView {
                    Text(answer(message)).font(.body).lineSpacing(2).textSelection(.enabled)
                        .environment(\.openURL, OpenURLAction { url in
                            guard url == Self.app else { return .systemAction }
                            model.showChat()
                            return .handled
                        })
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, PanelSection.padding)
                        .padding(.bottom, 14)
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollIndicators(.never) } }
                .modifier(FadedEdge(height: 14))
                .padding(.bottom, -10)
                .melts()
            }
            if let sent = chat.sent {
                UserBubble(text: sent).font(.body).lineLimit(3).padding(.leading, 48).frame(maxWidth: .infinity, alignment: .trailing).melts()
            }
            if session.state == .working {
                // In one line, however long it is.
                Melting(session.detail, alignment: .leading, scale: 1) { ShimmerText(session.detail.count > 48 ? session.detail.prefix(47) + "…" : session.detail, font: .systemFont(ofSize: 13)) }
                    .padding(.horizontal, PanelSection.padding)
                    .melts()
            }
            // There while its app is still being looked for, or the panel would grow once it's found.
            if chat.host?.takesMessages != false {
                HStack(spacing: 6) {
                    TextField(chat.host.map { "\(chat.state == .sending ? "Sending to" : "Reply in") \($0.name)" } ?? "Reply", text: $model.reply, axis: .vertical)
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
            if let note { Text(note).font(.subheadline).foregroundStyle(isFailed ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary)).fixedSize(horizontal: false, vertical: true)
                .multilineTextAlignment(.center).frame(maxWidth: .infinity).melts() }
        }
        .animation(Melt.pace, value: [chat.message == nil ? "" : "message", chat.sent ?? "", session.state == .working ? "working" : "", note ?? "", chat.host?.takesMessages == false ? "" : "field"])
    }

    private var isFailed: Bool { if case .failed = chat.state { return true } else { return false } }

    /// The field says where a reply goes. This is only for what the user has to know.
    private var note: String? {
        guard let host = chat.host else { return nil }
        switch chat.state {
        case .ready, .sending, .sent: return host.takesMessages ? nil : "Answer it in \(host.name)."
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
            FittedHeight(limit: 480) { ScrollView { settings.padding(.bottom, 20) }.scrollIndicators(.never).scrollBounceBehavior(.basedOnSize) }
                .modifier(FadedEdge())
                .padding(.bottom, -PanelContent.margin)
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

    private var settings: some View {
        VStack(alignment: .leading, spacing: 14) {
            group("AI") {
                ForEach(AI.allCases, id: \.self) { ai in
                    if ai != AI.allCases.first { Divider() }
                    action(ai.name, status(ai)) { control(ai) }
                }
            }
            .task(id: isShown) {
                while isShown, !Task.isCancelled {
                    await model.ai.look()
                    // What's still to be set up is, in another window. The rest can wait.
                    for _ in 0..<10 where !Task.isCancelled {
                        try? await Task.sleep(for: .seconds(3))
                        await model.ai.look(isNew: true)
                    }
                }
            }
            if !model.appList.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    group("Apps") {
                        ForEach(model.appList, id: \.name) { app in
                            if app.name != model.appList.first?.name { Divider() }
                            AppChoiceRow(app: app, model: model)
                        }
                    }
                    Text("Switch off an app to hide its agents. The pinned one has a button on the front page.")
                        .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(.horizontal, PanelSection.padding)
                }
                .task(id: isShown) { if isShown { model.lookForApps() } }
            }
            if Dictation.isAvailable {
                group("Dictation") {
                    Toggle(isOn: Binding(get: { model.dictation.isOn }, set: { model.dictation.isOn = $0 })) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Dictate with the \(Image(systemName: "globe")) key").accessibilityLabel("Dictate with the Globe key")
                            Text("Hold it and talk, or press it twice.").font(.subheadline).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .toggleStyle(.switch)
                    if !model.dictation.last.isEmpty {
                        Divider()
                        action("Last dictation", model.dictation.last) { CopyButton { model.dictation.copy() } }
                    }
                    if model.dictation.isOn, !Permission.accessibility.isGranted {
                        Divider()
                        action("Allow it to type", "Turn on Notch under Accessibility.") { Button("Open") { Permission.accessibility.openSettings() } }
                    }
                    if model.dictation.isOn, Dictation.isKeyShared {
                        Divider()
                        action("macOS uses this key too", "Set it to Do Nothing under Keyboard.") {
                            Button("Open") { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension")!) }
                        }
                    }
                }
            }
            group("General") {
                row("Open at login", nil, Binding(get: { opensAtLogin }, set: { on in
                    try? on ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
                    AtLogin.last = SMAppService.mainApp.status == .enabled
                    opensAtLogin = AtLogin.last
                }))
                .task(id: isShown) { if isShown { opensAtLogin = await AtLogin.look() } }
                Divider()
                row("Follow Claude Code", "Shows what your sessions are doing.",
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
                    row("Keep calls on this Mac", "Notes are rougher without your AI.", $calls.staysHere)
                    if !calls.isPrepared {
                        Divider()
                        action("Understand you better", "For dictation and calls. \(CallHelper.size), once.") {
                            if calls.isPreparing { ProgressView().controlSize(.small).accessibilityLabel("Downloading") } else { Button("Download") { calls.prepare() } }
                        }
                    }
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                SectionTitle("This Mac").padding(.leading, PanelSection.padding)
                UsageSection(model: model)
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
            LinkButton("Show the first steps again") { model.openWelcome() }.padding(.leading, PanelSection.padding)
        }
    }

    private func status(_ ai: AI) -> String {
        switch model.ai.states[ai] {
        case nil: return "Checking"
        case .missing: return "Needs \(ai.programName), which isn't installed"
        case .signedOut: return "Not signed in"
        case .connected: return model.ai.chosen == ai ? "Answers questions and writes up calls" : "Connected"
        }
    }

    private func control(_ ai: AI) -> some View {
        Melting("\(model.ai.states[ai].map { "\($0)" } ?? "") \(model.ai.chosen == ai)", alignment: .trailing, scale: 1) { choice(ai) }
    }

    @ViewBuilder private func choice(_ ai: AI) -> some View {
        switch model.ai.states[ai] {
        case nil: ProgressView().controlSize(.small)
        case .missing: Button("Get") { NSWorkspace.shared.open(ai.download) }.accessibilityLabel("Get \(ai.programName)")
        case .signedOut: Button("Sign in") { Task { await ai.signIn(in: model.assistant.directory) } }.accessibilityLabel("Sign in to \(ai.name)")
        case .connected:
            if model.ai.chosen == ai { Label("In use", systemImage: "checkmark").font(.callout).foregroundStyle(.secondary) } else {
                Button("Use") { model.ai.choose(ai) }.accessibilityLabel("Use \(ai.name)")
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
        BackRow(back: back) {
            VStack(alignment: .leading, spacing: 1) {
                // With something under it, it opened from a line that looks like this.
                Text(title).font(subtitle == nil ? .headline : .body.weight(.medium)).help(title).accessibilityAddTraits(.isHeader)
                if let subtitle, !subtitle.isEmpty { Text(subtitle).font(.subheadline).foregroundStyle(.secondary) }
            }
            .lineLimit(1)
            Spacer(minLength: 8)
            actions()
        }
    }
}

/// The top of a page, laid out like a line of the front page: a name is where it was in the line that led here.
struct BackRow<Content: View>: View {
    let back: () -> Void
    @ViewBuilder var content: () -> Content

    var body: some View {
        HStack(spacing: PanelColumns.gap) {
            // Round buttons are centered over the symbols below them, so this one is left of where a picture would be.
            CircleButton("Back", symbol: "chevron.left", action: back).frame(width: PanelColumns.text - PanelColumns.gap - PanelColumns.button, alignment: .leading)
            HStack(spacing: 8, content: content)
        }
        .padding(.horizontal, PanelColumns.button)
        .frame(minHeight: PanelColumns.row)
        // A line has air above and below it. Below this one the page's own spacing is enough, as if it were no taller than its buttons.
        .padding(.bottom, (28 - PanelColumns.row) / 2)
    }
}

extension PageHeader where Actions == EmptyView {
    init(title: String, back: @escaping () -> Void) { self.init(title: title, back: back) { EmptyView() } }
}

/// Asking takes long enough to feel, so the last answer is shown until the new one is in.
@MainActor
enum AtLogin {
    static var last = true

    static func look() async -> Bool {
        last = await Task.detached { SMAppService.mainApp.status == .enabled }.value
        return last
    }
}
