import SwiftUI

/// The conversation: latest answer on top, the field to ask from below it.
struct AskView: View {
    @ObservedObject var assistant: AssistantModel
    @FocusState private var isFocused: Bool
    @State private var answerHeight: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !assistant.question.isEmpty {
                Text(assistant.question).font(.callout).foregroundStyle(.secondary).lineLimit(2)
            }
            if !assistant.answer.isEmpty { answer }
            if let problem = assistant.problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .symbolRenderingMode(.multicolor)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let confirmation = assistant.confirmation {
                VStack(alignment: .leading, spacing: 10) {
                    Text(confirmation.question).font(.headline).fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Spacer()
                        Button("Cancel", role: .cancel) { assistant.resolve(false) }
                        Button(confirmation.button) { assistant.resolve(true) }.buttonStyle(.borderedProminent)
                    }
                }
            } else if case .busy(let status) = assistant.phase {
                HStack(spacing: 10) {
                    Image(systemName: "ellipsis")
                        .symbolEffect(.variableColor.iterative, isActive: !reduceMotion)
                        .frame(width: 20)
                        .accessibilityHidden(true)
                    Text(status)
                }
                .foregroundStyle(.secondary)
                .frame(minHeight: 28)
            } else {
                field
            }
        }
        .padding(EdgeInsets(top: 14, leading: 20, bottom: 18, trailing: 20))
        .onAppear { isFocused = true }
        .onChange(of: assistant.phase) {
            // The field is gone while busy, so it needs focus again afterwards.
            if case .busy = assistant.phase { isFocused = false } else { isFocused = true }
        }
    }

    private var answer: some View {
        ScrollView {
            Text(assistant.answer)
                .font(.title3)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { answerHeight = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: min(max(answerHeight, 22), 280))
    }

    private var field: some View {
        let isListening = assistant.phase == .listening
        return HStack(spacing: 10) {
            TextField(isListening ? "Listening" : assistant.answer.isEmpty ? "Ask anything" : "Ask a follow-up",
                      text: Binding(get: { assistant.draft }, set: { if $0 != assistant.draft { assistant.typed($0) } }))
                .textFieldStyle(.plain)
                .font(.title3)
                .focused($isFocused)
                .onSubmit { assistant.send() }
            Button {
                isListening ? assistant.typed(assistant.draft) : assistant.listen()
            } label: {
                Image(systemName: isListening ? "waveform" : "mic.fill",
                      variableValue: isListening ? 0.2 + assistant.level * 0.8 : 1)
                    .font(.title3)
                    .foregroundStyle(isListening ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isListening ? "Stop listening" : "Speak")
            .help(isListening ? "Stop listening" : "Speak")
        }
    }
}
