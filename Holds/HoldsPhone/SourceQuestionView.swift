import HoldsUI
import SwiftUI
import SyncCore

/// Build 6V, mockup S6iPhone screen 2: a source in Settings with no calendar
/// on this iPhone. Its actions sit in a card of its own below.
struct UnlinkedSourceRow: View {
    let entry: SourceEntry
    let state: SourceState?

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.displayTitle)
                    .font(.system(size: 17))
                Text(SourceText.status(state, on: PhoneModel.deviceName))
                    .font(.system(size: 13))
                    .foregroundStyle(HoldsPalette.amber)
            }
            Spacer(minLength: 8)
            if let tag = SourceText.fromTag(entry, on: PhoneModel.deviceName) {
                Text(tag)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Ink.secondary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Ink.veil(0.10)))
            }
        }
        .frame(minHeight: Space.rowHeight - 2 * Space.rowBand)
        .padding(.horizontal, Space.card)
        .padding(.vertical, Space.rowBand)
    }
}

/// A one-line action in a card, like "Sync now".
struct SourceActionRow: View {
    let title: String
    let color: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 17))
                .foregroundStyle(color)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: Space.rowHeight)
                .padding(.horizontal, Space.card)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Build 6V, mockup S6iPhone screen 1: "Which “Home” do you mean?", or a pick
/// for a source not found here.
struct SourceQuestionView: View {
    let model: PhoneModel
    let question: SourceQuestion
    @State private var choice: String?

    private var candidates: [PhoneCalendar] {
        question.candidates.compactMap { id in model.calendars.first { $0.id == id } }
    }

    var body: some View {
        NavigationStack {
            OnboardingPage(
                button: "Use this one",
                enabled: choice != nil,
                secondaryTitle: "None of these",
                secondary: question.mode == .sameName ? { model.answer(question, calendarID: nil) } : nil,
                action: { model.answer(question, calendarID: choice) }
            ) {
                StepHeader(step: "One quick question", title: question.heading(),
                           text: question.body(on: PhoneModel.deviceName))
                GroupCard(
                    label: question.listLabel(on: PhoneModel.deviceName),
                    note: candidates.isEmpty ? "No other calendars on this iPhone." : nil
                ) {
                    CalendarChecklist(
                        calendars: candidates,
                        isOn: { $0.id == choice },
                        toggle: { choice = $0.id }
                    )
                }
                if question.mode == .sameName {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(question.whyTitle)
                            .font(.system(size: 16, weight: .medium))
                        Text(question.whyText)
                            .font(.system(size: 14))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(Space.card)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .glassCard()
                }
            }
            .background(HoldsBackground())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { model.dismissSourceQuestion() }
                        .tint(Tone.link)
                }
            }
        }
        .interactiveDismissDisabled()
        .onAppear {
            if question.mode == .sameName { choice = candidates.first?.id }
        }
    }
}
