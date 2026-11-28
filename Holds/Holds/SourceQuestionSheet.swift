import HoldsUI
import SwiftUI
import SyncCore

/// Build 6V, mockup S6Mac: a source in Settings with no calendar on this Mac,
/// with what to do about it.
struct UnlinkedSourceRow: View {
    let model: AppModel
    let entry: SourceEntry
    @State private var confirmsRemove = false

    private var target: String {
        model.targetCalendar?.title ?? "your work calendar"
    }

    var body: some View {
        let state = model.sourceStates[entry.key]
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.displayTitle)
                    Text(SourceText.status(state, on: AppModel.deviceName))
                        .font(.caption)
                        .foregroundStyle(HoldsPalette.amber)
                }
                Spacer()
                if let tag = SourceText.fromTag(entry, on: AppModel.deviceName) {
                    Text(tag)
                        .font(.caption)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Color.secondary.opacity(0.18)))
                }
            }
            Text(SourceText.note(entry, state: state, on: AppModel.deviceName) + " "
                 + SourceText.removeNote(entry, target: target))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button("Pick a calendar…") { model.askAbout(entry) }
                Button("Remove \(entry.displayTitle)…", role: .destructive) { confirmsRemove = true }
            }
        }
        .padding(.vertical, 2)
        .alert(SourceText.removeQuestion(entry), isPresented: $confirmsRemove) {
            Button("Cancel", role: .cancel) {}
            Button("Remove", role: .destructive) { model.removeSource(entry) }
        } message: {
            Text(SourceText.removeMessage(entry, target: target))
        }
    }
}

/// Build 6V, mockup S6Mac screen 1: "Which “Home” do you mean?", or a pick
/// for a source not found here. A sheet over Settings.
struct SourceQuestionSheet: View {
    let model: AppModel
    let question: SourceQuestion
    @State private var choice: String?

    private var candidates: [CalendarInfo] {
        question.candidates.compactMap { id in model.calendars.first { $0.id == id } }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(question.heading())
                .font(.system(size: 15, weight: .semibold))
            Text(question.body(on: AppModel.deviceName))
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 0) {
                ForEach(Array(candidates.enumerated()), id: \.element.id) { index, calendar in
                    if index > 0 { Divider() }
                    Button {
                        choice = calendar.id
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: choice == calendar.id ? "checkmark.square.fill" : "square")
                                .font(.system(size: 15))
                                .foregroundStyle(choice == calendar.id
                                                 ? AnyShapeStyle(HoldsPalette.rgb(111, 168, 153))
                                                 : AnyShapeStyle(.secondary))
                            VStack(alignment: .leading, spacing: 1) {
                                Text(calendar.title)
                                Text(calendar.account)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                if candidates.isEmpty {
                    Text("No other calendars on this Mac.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                }
            }
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.08)))
            if question.mode == .sameName {
                Text(question.whyText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if question.mode == .sameName {
                    Button("None of these") { model.answer(question, calendarID: nil) }
                        .buttonStyle(.link)
                }
                Spacer()
                Button("Cancel") { model.dismissSourceQuestion() }
                    .keyboardShortcut(.cancelAction)
                Button("Use this one") { model.answer(question, calendarID: choice) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(choice == nil)
            }
        }
        .padding(22)
        .frame(width: 420)
        .tint(HoldsPalette.rgb(111, 168, 153))
        .onAppear {
            if question.mode == .sameName { choice = candidates.first?.id }
        }
    }
}
