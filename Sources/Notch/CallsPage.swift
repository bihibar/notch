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
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(days, id: \.day) { day in
                            Text(day.day).font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(.top, 8).padding(.bottom, 2).padding(.leading, 8)
                                .accessibilityAddTraits(.isHeader)
                            ForEach(day.notes) { NoteRow(note: $0, model: model, calls: calls) }
                        }
                    }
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

private struct NoteRow: View {
    let note: CallsModel.Note
    let model: AppModel
    let calls: CallsModel
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 6) {
            Button { model.note = note } label: {
                HStack {
                    Text(note.title).font(.body.weight(.medium)).lineLimit(1)
                    Spacer()
                    if let date = note.date { Text(date.formatted(date: .omitted, time: .shortened)).font(.callout).monospacedDigit().foregroundStyle(.secondary) }
                }
                .frame(minHeight: 26)
            }
            .buttonStyle(RowButton())
            CircleButton("Move to Trash", symbol: "trash") { calls.remove(note) }.opacity(isHovered ? 1 : 0)
        }
        .padding(.leading, 8)
        .onHover { isHovered = $0 }
    }
}

private struct NoteView: View {
    let note: CallsModel.Note
    let model: AppModel
    let calls: CallsModel
    @State private var document: CallDocument?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                CircleButton("All calls", symbol: "chevron.left") { model.note = nil }
                Text(document?.title ?? note.title).font(.headline).lineLimit(1).help(document?.title ?? note.title).accessibilityAddTraits(.isHeader)
                Spacer()
                CircleButton("Copy notes and transcript", symbol: "doc.on.doc") { calls.copy(note) }
                CircleButton("Open the file", symbol: "arrow.up.forward") { calls.open(note) }
                CircleButton("Move to Trash", symbol: "trash") { calls.remove(note); model.note = nil }
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    if let document { ForEach(Array(document.blocks.enumerated()), id: \.offset) { BlockView(block: $0.element) } }
                    else { Text("This call's file can't be read.").foregroundStyle(.secondary) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
                .padding(.vertical, 6)
            }
            .scrollIndicators(.never)
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: 420)
        }
        .onChange(of: note, initial: true) { document = calls.document(note) }
    }
}

private struct BlockView: View {
    let block: CallDocument.Block

    var body: some View {
        switch block {
        case .heading(let text): Text(text).font(.title3.weight(.semibold)).padding(.top, 12).accessibilityAddTraits(.isHeader)
        case .text(let text): styled(text)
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
