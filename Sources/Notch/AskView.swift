import NotchCore
import SwiftUI
import UniformTypeIdentifiers

/// The conversation, with the field to write in below it.
struct AskView: View {
    let assistant: AssistantModel
    @State private var height: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let instrument = assistant.instrument { HarmoniumView(instrument: instrument, back: assistant.goBack) }
        else if assistant.isHearing { VoiceView(assistant: assistant) }
        else { chat.animation(reduceMotion ? nil : .smooth(duration: 0.25), value: assistant.phase) }
    }

    private var chat: some View {
        VStack(alignment: .leading, spacing: 12) {
            PageHeader(title: "Ask", back: assistant.goBack) {
                if !assistant.messages.isEmpty { CircleButton("Start over", symbol: "square.and.pencil") { assistant.startOver() } }
            }
            if !assistant.messages.isEmpty || isBusy { conversation.padding(.top, 4).padding(.bottom, 8).melts() }
            if let ai = assistant.ai, ai.isMissing, !isBusy { NoAI(ai: ai, assistant: assistant) }
            else if let problem = assistant.problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .symbolRenderingMode(.multicolor)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, PanelColumns.inset)
                    .melts()
            }
            if let confirmation = assistant.confirmation { ConfirmationCard(confirmation: confirmation, answer: assistant.resolve).melts() }
            // Not while it's still answering: leaving then would lose the reply.
            else if let permission = assistant.permission, !isBusy { PermissionCard(permission: permission, open: assistant.openSettings).melts() }
            Composer(assistant: assistant)
        }
        .animation(Melt.pace, value: [assistant.messages.isEmpty ? "" : "messages", assistant.problem ?? "", assistant.confirmation?.question ?? "", assistant.permission == nil ? "" : "permission"])
    }

    private var isBusy: Bool { if case .busy = assistant.phase { return true } else { return false } }

    /// Only the newest answer can still be on its way, or have something to pick.
    private func view(of message: AssistantModel.Message) -> some View {
        let isLast = message.id == assistant.messages.last?.id
        let pick: ((String) -> Void)? = isLast && !isBusy ? { assistant.pick($0) } : nil
        let isWhole = !isLast || !isBusy
        return MessageView(message: message, drawing: message.isUser ? Drawing("") : assistant.drawing(of: message, isWhole: isWhole), isWhole: isWhole, pick: pick).equatable()
    }

    /// The weather with its hours, and the question above it.
    private static let room: CGFloat = 410

    private var conversation: some View {
        FittedHeight(limit: Self.room) { ScrollView {
            // An answer belongs to its question, so the next question is further away.
            VStack(alignment: .leading, spacing: 18) {
                ForEach(assistant.messages) { view(of: $0).padding(.top, $0.isUser && $0.id != assistant.messages.first?.id ? 10 : 0) }.melts()
                if let status = assistant.status { StatusLine(text: status).padding(.leading, PanelColumns.answer).melts() }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .defaultScrollAnchor(.bottom)
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicators(.never) }
        // Lines leaving at the top fade out instead of being cut.
        .mask {
            VStack(spacing: 0) {
                LinearGradient(colors: [.black.opacity(height > Self.room ? 0 : 1), .black], startPoint: .top, endPoint: .bottom).frame(height: 18)
                Color.black
            }
        }
    }
}

/// Nobody to answer yet. Still something to do.
private struct NoAI: View {
    let ai: AIConnection
    let assistant: AssistantModel
    private static let guide = URL(string: "https://github.com/bihibar/notch#connect-an-ai")!

    var body: some View {
        VStack(spacing: 14) {
            VStack(spacing: 4) {
                Text("It can't do much yet").font(.headline)
                Text("Connect Claude or ChatGPT, and it will.").font(.callout).foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)
            HStack(spacing: 8) {
                Button("Have fun anyway") { assistant.play() }
                Button("Connect") {
                    NSWorkspace.shared.open(Self.guide)
                    assistant.close()
                }
                .prominentGlassButton()
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 10).padding(.bottom, 14)
        // It's gone as soon as one is connected.
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(4))
                await ai.look()
            }
        }
    }
}

/// What's happening, with light passing through it.
private struct StatusLine: View {
    let text: String
    var body: some View {
        // The words are drawn once, so other words are another view.
        Melting(text, alignment: .leading, scale: 1) { ShimmerText(text, font: .systemFont(ofSize: 13, weight: .medium)) }
    }
}

/// Talking. Whoever has the floor has the panel: the user's words while they speak, then the answer with their question above it.
/// The light behind this is `VoiceGlow`, drawn by the panel.
private struct VoiceView: View {
    let assistant: AssistantModel
    /// On the smallest screen everything else still fits around it.
    private static let room = min(460, (NSScreen.screens.map(\.frame.height).min() ?? 900) - 240)
    static let mine = Color(red: 0.56, green: 0.74, blue: 1)

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var spoken: String { assistant.isInCall ? assistant.spoken : assistant.draft }

    var body: some View {
        VStack(spacing: 18) {
            if !spoken.isEmpty {
                words(spoken).foregroundStyle(Self.mine)
            } else if assistant.asked.isEmpty, assistant.drawing.pieces.isEmpty {
                words(assistant.isStartingUp ? "One moment" : "Go ahead, I'm listening.")
            } else {
                if !assistant.asked.isEmpty {
                    Text(assistant.asked).font(.callout).foregroundStyle(Self.mine).lineLimit(2).truncationMode(.head).multilineTextAlignment(.center)
                        .padding(.horizontal, PanelColumns.answer)
                }
                // Goes away once everything is there, and the answer moves up into its place.
                if let status = assistant.status { StatusLine(text: status).transition(Melt(scale: 1)) }
                if !assistant.drawing.pieces.isEmpty {
                    FittedHeight(limit: Self.room) {
                        ScrollView { DrawingView(drawing: assistant.drawing, pick: assistant.pick) }.scrollBounceBehavior(.basedOnSize).scrollIndicators(.never).scrollClipDisabled()
                    }
                }
            }
            if let confirmation = assistant.confirmation { ConfirmationCard(confirmation: confirmation, answer: assistant.resolve) }
            else if let permission = assistant.permission { PermissionCard(permission: permission, open: assistant.openSettings) }
        }
        // With the panel's own margin, words are as far from the top and bottom as from the sides. A card already is.
        .padding(.top, 22).padding(.bottom, assistant.confirmation != nil || assistant.permission != nil || spoken.isEmpty && assistant.drawing.pieces.last?.isCard == true ? 0 : PanelColumns.answer)
        // Words alone are in the middle. A question stays where it is while its answer grows below it.
        .frame(maxWidth: .infinity, minHeight: 124, alignment: spoken.isEmpty && !assistant.asked.isEmpty ? .top : .center)
        .animation(reduceMotion ? nil : .smooth(duration: 0.4), value: assistant.status == nil)
        .accessibilityElement(children: .contain)
        .accessibilityAction(.escape) { assistant.showChat() }
    }

    private func words(_ text: String) -> some View {
        LiveText(text: text, limit: 4).font(.title3.weight(.medium)).shadow(color: .black.opacity(0.35), radius: 6)
    }
}

private struct MessageView: View, Equatable {
    let message: AssistantModel.Message
    let drawing: Drawing
    let isWhole: Bool
    let pick: ((String) -> Void)?
    /// When it came on screen, such as after talking.
    @State private var wasWhole: Bool

    init(message: AssistantModel.Message, drawing: Drawing, isWhole: Bool, pick: ((String) -> Void)?) {
        (self.message, self.drawing, self.isWhole, self.pick) = (message, drawing, isWhole, pick)
        _wasWhole = State(initialValue: isWhole)
    }

    /// Older messages stay as they are while the last one grows. What picking does never changes, only whether it's possible.
    nonisolated static func == (old: Self, new: Self) -> Bool {
        old.message == new.message && old.isWhole == new.isWhole && (old.pick == nil) == (new.pick == nil)
    }

    var body: some View {
        if message.isUser {
            VStack(alignment: .trailing, spacing: 6) {
                if !message.pictures.isEmpty {
                    HStack(spacing: 6) { ForEach(message.pictures) { Thumbnail(picture: $0, height: 64) } }
                }
                UserBubble(text: message.text)
            }
            .font(.body)
            .textSelection(.enabled)
            .padding(.leading, 48)
            .frame(maxWidth: .infinity, alignment: .trailing)
        } else {
            DrawingView(drawing: drawing, mayCenter: false, isOld: wasWhole, pick: pick)
        }
    }
}

/// What the user wrote, at the right.
struct UserBubble: View {
    let text: String

    var body: some View {
        Text(text)
            .foregroundStyle(.black)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(.white.opacity(0.9), in: UnevenRoundedRectangle(topLeadingRadius: 16, bottomLeadingRadius: 16,
                                                                        bottomTrailingRadius: 5, topTrailingRadius: 16, style: .continuous))
    }
}

private struct Thumbnail: View {
    let picture: Picture
    let height: CGFloat

    var body: some View {
        Image(nsImage: picture.preview)
            .resizable()
            .scaledToFill()
            .frame(width: min(height * 1.7, height * picture.preview.size.width / max(1, picture.preview.size.height)), height: height)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(.white.opacity(0.2)) }
            .accessibilityLabel("Attached picture")
    }
}

private struct ConfirmationCard: View {
    let confirmation: AssistantModel.Confirmation
    let answer: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(confirmation.question).font(.callout.weight(.medium)).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { answer(false) }
                Button(confirmation.button) { answer(true) }.prominentGlassButton()
            }
        }
        .padding(12)
        .glassSurface(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

private struct PermissionCard: View {
    let permission: Permission
    let open: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(permission.reason).font(.callout.weight(.medium)).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Open Settings", action: open).prominentGlassButton()
            }
        }
        .padding(12)
        .glassSurface(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

/// The field, with pictures, the screen and the microphone at hand.
private struct Composer: View {
    let assistant: AssistantModel
    @FocusState private var isFocused: Bool

    private var isListening: Bool { assistant.phase == .listening }
    private var isBusy: Bool { if case .busy = assistant.phase { return true } else { return false } }
    private var canSend: Bool { !isListening && !(assistant.draft.isEmpty && assistant.attachments.isEmpty) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !assistant.attachments.isEmpty {
                HStack(spacing: 8) {
                    ForEach(assistant.attachments) { picture in
                        Thumbnail(picture: picture, height: 44).overlay(alignment: .topTrailing) {
                            Button { assistant.detach(picture) } label: { Image(systemName: "xmark.circle.fill") }
                                .buttonStyle(.plain)
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(.white, .black.opacity(0.7))
                                .offset(x: 5, y: -5)
                                .accessibilityLabel("Remove picture")
                        }
                    }
                    .transition(Melt())
                }
                .padding(.leading, 6)
                .melts()
            }
            HStack(spacing: 6) {
                CircleButton("Attach a picture", symbol: "plus", action: choose)
                CircleButton("Attach a screenshot of the screen", symbol: "macwindow") { assistant.attachScreen() }
                TextField(assistant.messages.isEmpty ? "Ask or tell it what to do" : "Reply", text: Binding(
                    get: { assistant.draft }, set: { if $0 != assistant.draft { assistant.typed($0) } }), axis: .vertical)
                    .lineLimit(1...4)
                    .textFieldStyle(.plain)
                    .font(.body)
                    .focused($isFocused)
                    .onSubmit { assistant.send() }
                    .padding(.horizontal, 4)
                // One button, so the microphone turns into the arrow.
                let sends = canSend && !isBusy
                CircleButton(sends ? "Send" : "Speak", symbol: sends ? "arrow.up" : "mic.fill", isProminent: sends) { if sends { assistant.send() } else { assistant.talk() } }
                    .disabled(isBusy)
            }
            .padding(5)
            .glassSurface(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .animation(Melt.pace, value: assistant.attachments.map(\.id))
        .onAppear { isFocused = true }
        .onChange(of: isFocused) {
            // Focus selects everything, and the next letter would replace what was just said.
            guard isFocused, !assistant.draft.isEmpty else { return }
            DispatchQueue.main.async {
                // Not `keyWindow`: that can be missing, since another app stays in front.
                guard let editor = NSApp.windows.lazy.compactMap({ $0.firstResponder as? NSTextView }).first else { return }
                editor.setSelectedRange(NSRange(location: (editor.string as NSString).length, length: 0))
            }
        }
        .onChange(of: assistant.phase) { if !isBusy { isFocused = true } }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        NSApp.activate()
        panel.begin { response in
            if response == .OK { assistant.attach(panel.urls.compactMap(Picture.init(file:))) }
        }
    }
}

/// Looks like the field and opens the conversation.
struct AskButton: View {
    let assistant: AssistantModel

    var body: some View {
        HStack(spacing: 6) {
            Button { assistant.open() } label: {
                HStack {
                    Text("Ask anything")
                    Spacer()
                }
                .foregroundStyle(.secondary)
                .padding(.leading, PanelSection.padding - 5)
                .frame(minHeight: 28)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Ask anything, or press \(HotKey.label) to talk")
            CircleButton("Speak", symbol: "mic.fill") {
                assistant.open()
                assistant.talk()
            }
        }
        .padding(5)
        .glassSurface(Capsule())
    }
}

struct CircleButton: View {
    let title: String
    let symbol: String
    let value: Double
    let isProminent: Bool
    let tint: Color?
    let size: CGFloat
    let action: () -> Void
    @State private var isHovered = false

    init(_ title: String, symbol: String, value: Double = 1, isProminent: Bool = false, tint: Color? = nil, size: CGFloat = 28, action: @escaping () -> Void) {
        self.title = title
        self.symbol = symbol
        self.value = value
        self.isProminent = isProminent
        self.tint = tint
        self.size = size
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Melting(symbol) {
                Image(systemName: symbol, variableValue: value)
                    .font(.system(size: size * 0.43, weight: .semibold))
                    .foregroundStyle(isProminent ? .black : .white)
            }
                .frame(width: size, height: size)
                .glassSurface(Circle(), tint: tint ?? (isProminent ? .white.opacity(0.92) : isHovered ? .white.opacity(0.2) : nil), isInteractive: true)
                .contentShape(Circle())
                .animation(Melt.pace, value: isProminent)
                .animation(.easeOut(duration: 0.12), value: isHovered)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityLabel(title)
        .help(title)
    }
}
