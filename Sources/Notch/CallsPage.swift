import NotchCore
import SwiftUI

/// Every call there are notes from, and the one that's being read.
struct CallsPage: View {
    let model: AppModel
    @ObservedObject var calls: CallsModel

    var body: some View {
        if let note = model.note { NoteView(note: note, model: model, calls: calls) } else { list }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 10) {
            PageHeader(title: "Calls") { model.page = .home }
            if calls.notes.isEmpty {
                Text("Notes and transcripts of your calls will be here.").foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity).padding(.vertical, 40)
            } else {
                FittedHeight(limit: 400) { ScrollView {
                    LongStack(count: calls.notes.count, spacing: 14) {
                        ForEach(days, id: \.day) { day in
                            VStack(alignment: .leading, spacing: 6) {
                                SectionTitle(day.day).padding(.leading, PanelSection.padding)
                                VStack(spacing: 0) { ForEach(day.notes) { NoteRow(note: $0, model: model, calls: calls) }.melts() }.modifier(PanelSection(vertical: 6))
                            }
                            .melts()
                        }
                    }
                    .animation(Melt.pace, value: calls.notes.map(\.id))
                }
                .scrollBounceBehavior(.basedOnSize) }
            }
        }
    }

    private var days: [(day: String, notes: [CallsModel.Note])] {
        var days: [(day: String, notes: [CallsModel.Note])] = []
        for note in calls.notes {
            let day = note.date.map(Self.name) ?? "Earlier"
            if days.last?.day == day { days[days.count - 1].notes.append(note) } else { days.append((day, [note])) }
        }
        return days
    }

    private static func name(_ date: Date) -> String {
        if Calendar.current.isDateInToday(date) { return "Today" }
        if Calendar.current.isDateInYesterday(date) { return "Yesterday" }
        let isThisYear = Calendar.current.isDate(date, equalTo: Date(), toGranularity: .year)
        return date.formatted(isThisYear ? .dateTime.weekday(.wide).day().month(.wide) : .dateTime.day().month(.wide).year())
    }
}

/// Lazy only when there's much more than fits. A lazy stack guesses its height at first, and the panel would follow every guess; one
/// that's longer than the panel is as tall as the panel either way.
private struct LongStack<Content: View>: View {
    let count: Int
    let spacing: CGFloat
    @ViewBuilder let content: () -> Content

    var body: some View {
        if count > 40 { LazyVStack(alignment: .leading, spacing: spacing, content: content) } else { VStack(alignment: .leading, spacing: spacing, content: content) }
    }
}

private struct NoteRow: View {
    let note: CallsModel.Note
    let model: AppModel
    let calls: CallsModel
    @State private var isHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button { model.note = note } label: {
            HStack {
                Text(note.title).font(.body.weight(.medium)).lineLimit(1)
                Spacer()
                if let date = note.date {
                    Text(date.formatted(date: .omitted, time: .shortened)).font(.callout).monospacedDigit().foregroundStyle(.secondary).blur(radius: isHovered && !reduceMotion ? 5 : 0).opacity(isHovered ? 0 : 1)
                }
            }
            .frame(minHeight: 26)
        }
        .buttonStyle(RowButton())
        // Takes the place of the time under the pointer.
        .overlay(alignment: .trailing) {
            if isHovered { CircleButton("Move to Trash", symbol: "trash") { calls.remove(note) }.transition(Melt()) }
        }
        .animation(Melt.pace, value: isHovered)
        .onHover { isHovered = $0 }
        .accessibilityAction(named: "Move to Trash") { calls.remove(note) }
    }
}

private struct NoteView: View {
    let note: CallsModel.Note
    let model: AppModel
    let calls: CallsModel
    @State private var read: CallDocument?

    var body: some View {
        // Read before it's first shown, so the panel knows how tall to be.
        let document = read ?? calls.document(note)
        VStack(alignment: .leading, spacing: 12) {
            PageHeader(title: document?.title ?? note.title, back: { model.note = nil }) {
                CopyButton { calls.copy(note) }.help("Copy the notes and the transcript")
                Button("Open") { calls.open(note) }.help("Open the file")
                Button("Delete") { calls.remove(note); model.note = nil }.help("Move to the Trash")
            }
            FittedHeight(limit: 420) { ScrollView {
                LongStack(count: document?.blocks.count ?? 0, spacing: 8) {
                    if let document { ForEach(Array(document.blocks.enumerated()), id: \.offset) { BlockView(block: $0.element, isSource: $0.offset == 0) } }
                    else { Text("This call's file can't be read.").foregroundStyle(.secondary) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
                .padding(.top, 6)
                .padding(.bottom, 24)
                .padding(.horizontal, PanelSection.padding)
            }
            .scrollIndicators(.never)
            .scrollBounceBehavior(.basedOnSize) }
            .modifier(FadedEdge())
        }
        .onChange(of: note, initial: true) { read = calls.document(note) }
    }
}

private struct BlockView: View {
    let block: CallDocument.Block
    /// The first line: which app, and when.
    var isSource = false

    var body: some View {
        switch block {
        case .heading(let text): Text(text).font(.title3.weight(.semibold)).padding(.top, 12).accessibilityAddTraits(.isHeader)
        case .text(let text):
            if isSource { Text(text).font(.callout).foregroundStyle(.secondary) } else { styled(text) }
        case .bullet(let text):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("•").foregroundStyle(.secondary).accessibilityHidden(true)
                styled(text)
            }
        case .line(let time, let speaker, let text):
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(speaker ?? "You").fontWeight(.semibold).foregroundStyle(speaker == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(CallColor.others))
                    Text(time).monospacedDigit().foregroundStyle(.tertiary)
                }
                .font(.callout)
                styled(text)
            }
            .padding(.top, 4)
        }
    }

    private func styled(_ text: String) -> some View {
        Text((try? AttributedString(markdown: text)) ?? AttributedString(text)).font(.body).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
    }
}

enum CallColor { static let others = Color(red: 0.6, green: 0.78, blue: 1) }
