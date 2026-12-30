import NotchCore
import SwiftUI
import UniformTypeIdentifiers

/// The conversation, with the field to write in below it.
struct AskView: View {
    let assistant: AssistantModel
    @State private var height: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if assistant.isHearing { VoiceView(assistant: assistant) }
        else { chat.animation(reduceMotion ? nil : .snappy(duration: 0.25), value: assistant.phase) }
    }

    private var chat: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                CircleButton("Start over", symbol: "square.and.pencil") { assistant.startOver() }
                    .opacity(assistant.messages.isEmpty ? 0 : 1)
                    .disabled(assistant.messages.isEmpty)
                Spacer()
                CircleButton("Close", symbol: "xmark") { assistant.close() }
            }
            .overlay { Text("Ask").font(.headline).accessibilityAddTraits(.isHeader) }
            if !assistant.messages.isEmpty || isBusy { conversation }
            if let problem = assistant.problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .symbolRenderingMode(.multicolor)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let confirmation = assistant.confirmation { ConfirmationCard(confirmation: confirmation, answer: assistant.resolve) }
            // Not while it's still answering: leaving then would lose the reply.
            else if let permission = assistant.permission, !isBusy { PermissionCard(permission: permission, open: assistant.openSettings) }
            Composer(assistant: assistant)
        }
    }

    private var isBusy: Bool { if case .busy = assistant.phase { return true } else { return false } }

    private var conversation: some View {
        FittedHeight(limit: 300) { ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(assistant.messages) { MessageView(message: $0) }
                if case .busy(let status) = assistant.phase, assistant.confirmation == nil {
                    HStack(spacing: 8) {
                        WorkingDots(opacity: 0.6).accessibilityHidden(true)
                        Text(status).font(.callout).foregroundStyle(.secondary)
                    }
                }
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
                LinearGradient(colors: [.black.opacity(height > 300 ? 0 : 1), .black], startPoint: .top, endPoint: .bottom).frame(height: 18)
                Color.black
            }
        }
    }
}

/// Talking, without a transcript to read: who's speaking, the latest words, and a way to hang up.
/// What's being said, above the light from `VoiceGlow`, which the panel draws behind this.
private struct VoiceView: View {
    let assistant: AssistantModel

    private var status: String {
        if assistant.confirmation != nil { return "Yes or no?" }
        if assistant.isTalking { return "Talking" }
        if case .busy(let status) = assistant.phase { return status }
        return assistant.phase == .listening ? "Listening" : "One moment"
    }

    /// On a call both sides, otherwise only what the user is saying.
    private var words: String {
        let words = assistant.isInCall ? assistant.caption : assistant.draft
        return words.isEmpty ? "Go ahead, I'm listening." : words
    }

    var body: some View {
        VStack(spacing: 10) {
            Text(status)
                .font(.callout).foregroundStyle(.secondary).lineLimit(1)
            LiveText(text: words, limit: assistant.isReply ? 9 : 3)
                .font(.title3.weight(.medium))
                .shadow(color: .black.opacity(0.35), radius: 6)
                .padding(.vertical, 16)
            if let confirmation = assistant.confirmation { ConfirmationCard(confirmation: confirmation, answer: assistant.resolve) }
            else if let permission = assistant.permission { PermissionCard(permission: permission, open: assistant.openSettings) }
            // Room for the light.
            Color.clear.frame(height: 32)
        }
        .accessibilityElement(children: .contain)
        .accessibilityAction(.escape) { assistant.showChat() }
    }
}

private struct MessageView: View {
    let message: AssistantModel.Message

    var body: some View {
        if message.isUser {
            VStack(alignment: .trailing, spacing: 6) {
                if !message.pictures.isEmpty {
                    HStack(spacing: 6) { ForEach(message.pictures) { Thumbnail(picture: $0, height: 64) } }
                }
                Text(message.text)
                    .foregroundStyle(.black)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(.white.opacity(0.9), in: UnevenRoundedRectangle(topLeadingRadius: 16, bottomLeadingRadius: 16,
                                                                                bottomTrailingRadius: 5, topTrailingRadius: 16, style: .continuous))
            }
            .font(.body)
            .textSelection(.enabled)
            .padding(.leading, 48)
            .frame(maxWidth: .infinity, alignment: .trailing)
        } else {
            Text(message.text)
                .font(.body)
                .lineSpacing(2)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.trailing, 24)
        }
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
                }
                .padding(.leading, 6)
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
                if canSend && !isBusy {
                    CircleButton("Send", symbol: "arrow.up", isProminent: true) { assistant.send() }
                } else {
                    CircleButton("Speak", symbol: "mic.fill") { assistant.talk() }.disabled(isBusy)
                }
            }
            .padding(5)
            .glassSurface(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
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
                    Text("Ask or tell it what to do")
                    Spacer()
                    Text(HotKey.label).font(.callout)
                }
                .foregroundStyle(.secondary)
                .padding(.leading, 10)
                .frame(minHeight: 28)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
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
    let action: () -> Void
    @State private var isHovered = false

    init(_ title: String, symbol: String, value: Double = 1, isProminent: Bool = false, tint: Color? = nil, action: @escaping () -> Void) {
        self.title = title
        self.symbol = symbol
        self.value = value
        self.isProminent = isProminent
        self.tint = tint
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol, variableValue: value)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(isProminent ? .black : .white)
                .frame(width: 28, height: 28)
                .glassSurface(Circle(), tint: tint ?? (isProminent ? .white.opacity(0.92) : isHovered ? .white.opacity(0.2) : nil), isInteractive: true)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityLabel(title)
        .help(title)
    }
}
