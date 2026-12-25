import EventKit
import GoogleCalendar
import HoldsUI
import SwiftUI
import SyncCore
import UIKit

// Holds' own event screens (build E), from the approved mockup
// "iPhone v2 · Event details and editor" (iDetails, 2026-11-24 14:05):
// 1 details of a plan, 2 Holds' own editor, 3 details of a work meeting.
// Decisions 2026-11-25: a plan Holds can't change gets "Open in Calendar"
// with a note, as in the Mac mockup WinDetails; a repeating plan keeps its
// calendar; times change on a wheel under the row in 5-minute steps; a new
// plan opens in the same editor.

/// What the sheet shows: the details, or the editor.
enum EventSheet: Equatable {
    case details(EventDetails)
    case editor(PlanDraft)
    /// Asked before the editor of a new plan; the editor takes its place.
    case newPlans(NewPlanQuestion, start: Date)
}

// `EventDetails` (everything the details screen shows) moved to HoldsUI in
// the first build of stage 6, so the Mac reads the same fields (2026-11-28).

/// The plan in the editor. `editing` is nil for a new plan.
struct PlanDraft: Equatable {
    let editing: MoveInfo?
    let item: DayItem?
    /// The details the editor was opened from: Cancel goes back to them.
    let back: EventDetails?
    let title: String
    let start: Date
    let end: Date
    let calendarID: String
    /// A repeating plan keeps its calendar (decision 2026-11-25).
    let isRecurring: Bool
}

// `DayText` moved to HoldsUI with `EventDetails` (stage 6).

/// Colours from the iDetails mockup.
/// Build 6D: each with its light twin, dark enough to read on white.
private enum DetailsInk {
    static let secondary = Ink.secondary
    static let blocked = HoldsPalette.adaptive(dark: HoldsPalette.rgb(156, 207, 196), light: HoldsPalette.rgb(39, 110, 97))
    static let work = HoldsPalette.adaptive(dark: HoldsPalette.rgb(180, 192, 232), light: HoldsPalette.rgb(60, 78, 140))
    /// The Mac mockup's clock for "Not blocked yet".
    static let pending = HoldsPalette.adaptive(dark: HoldsPalette.rgb(217, 168, 96), light: HoldsPalette.rgb(158, 104, 22))
    static let delete = HoldsPalette.adaptive(dark: HoldsPalette.rgb(255, 105, 97), light: HoldsPalette.rgb(208, 52, 44))
}

/// The mockup puts 20 between the blocks of these screens.
private let blockGap: CGFloat = 20

/// The sheet: the details or the editor, switching in place.
struct EventSheetView: View {
    @Bindable var model: PhoneModel

    var body: some View {
        NavigationStack {
            switch model.sheet {
            case .details(let details):
                DetailsScreen(model: model, details: details)
            case .editor(let draft):
                EditorScreen(model: model, draft: draft)
                    // A fresh editor for every draft, so its fields start from it.
                    .id("\(draft.start.timeIntervalSinceReferenceDate)|\(draft.editing?.eventID ?? "new")")
            case .newPlans(let question, let start):
                NewPlanQuestionView(model: model, question: question,
                                    pick: { id in withAnimation(.easeInOut(duration: 0.25)) { model.answerNewPlans(id, start: start) } },
                                    cancel: { model.closeSheet() })
                    .transition(.opacity)
            case nil:
                Color.clear
            }
        }
    }
}

// MARK: 1 and 3 · Details

private struct DetailsScreen: View {
    let model: PhoneModel
    let details: EventDetails
    /// Build 10A.2: the meeting at Google, when this account is a guest.
    @State private var invite: InvitationCard?

    private var invitation: Invitation? { invite?.invitation }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: blockGap) {
                TitleBlock(details: details, statusLine: invitation.map { answerShown($0).statusLine })
                if let call = details.call {
                    CallCard(call: call)
                }
                InfoCard(details: details, hidesMyStatus: invitation != nil)
                if let invite, let invitation {
                    answerCard(invite, invitation)
                } else {
                    actions
                }
            }
            .padding(.horizontal, Space.screen)
            .padding(.top, blockGap)
            .padding(.bottom, 30)
        }
        .scrollIndicators(.hidden)
        .background(HoldsBackground())
        // Build 10A.2: ask Google once per screen, only for a meeting with
        // guests that someone else organizes, and only when signed in.
        .task(id: "\(details.externalID ?? "")|\(details.start.timeIntervalSinceReferenceDate)") {
            invite = nil
            // Only a meeting in the work calendar (Fable review 10A.2, 4).
            guard case .signedIn = model.google.status, details.isWork, details.mayBeInvitation,
                  let uid = details.externalID else { return }
            let card = InvitationCard(account: model.google, externalID: uid, start: details.start)
            let item = details.item
            card.onAnswered = { [model] answer, choice in
            model.noteAnswer(answer.rawValue, on: item, others: choice.others(after: answer)?.rawValue,
                             onlyNotAnswered: choice == .declineThisAcceptOthers)
        }
            await card.load()
            // Another meeting opened while waiting: this answer is not for it (review, 1).
            guard !Task.isCancelled else { return }
            invite = card
        }
        // A repeating meeting: the same question as for a repeating plan.
        .confirmationDialog(
            RepeatText.title(details.title, details.repeats),
            isPresented: Binding(get: { invite?.pendingSeriesAnswer != nil },
                                 set: { shown in
                                     guard !shown else { return }
                                     DispatchQueue.main.async { invite?.answerSeries(nil) }
                                 }),
            titleVisibility: .visible
        ) {
            // Mockup S10gSeriesAnswer: the verb is on each choice.
            if let pending = invite?.pendingSeriesAnswer {
                ForEach(pending.seriesChoices, id: \.self) { choice in
                    Button(pending.label(choice),
                           role: pending == .declined && choice != .declineThisAcceptOthers ? .destructive : nil) {
                        invite?.answerSeries(choice)
                    }
                }
            }
            Button("Cancel", role: .cancel) { invite?.answerSeries(nil) }
        } message: {
            // Mockup S10hRepeatTitle: which date "this one" is.
            Text(RepeatText.thisOne(details.start))
        }
        .navigationTitle("Details")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                SheetCloseButton { model.closeSheet() }
            }
        }
    }

    /// While an answer is on its way, the button pressed already looks chosen.
    private func answerShown(_ invitation: Invitation) -> InvitationAnswer {
        if case .sending(_, let answer) = invite?.phase { return answer }
        return invitation.answer
    }

    /// Mockup S10Login3, screen 6: Accept, Maybe, Decline, as in Calendar.
    private func answerCard(_ invite: InvitationCard, _ invitation: Invitation) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                ForEach(InvitationAnswer.choices, id: \.self) { choice in
                    let chosen = answerShown(invitation) == choice
                    // Mockup S10dAnswers: Accept green, Maybe pressed in, Decline red.
                    // Not disabled while sending: the card ignores a second tap,
                    // and the buttons do not dim.
                    Button(choice.button) { invite.choose(choice) }
                        .buttonStyle(AnswerButtonStyle(look: AnswerLook(google: chosen ? choice.rawValue : nil)))
                        .accessibilityAddTraits(chosen ? .isSelected : [])
                }
            }
            Text(invite.error ?? Invitation.answerNote(organizer: details.invitedBy ?? invitation.organizer))
                .font(.system(size: 13))
                .foregroundStyle(invite.error == nil ? AnyShapeStyle(DetailsInk.secondary) : AnyShapeStyle(DetailsInk.delete))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)
        }
    }

    @ViewBuilder
    private var actions: some View {
        let item = details.item
        if details.isWork, details.canOpenInCalendar {
            GroupCard(note: "Holds never changes work meetings. It only adds blocks.") {
                ActionRow(title: "Edit in work calendar", chevron: true) {
                    model.detailsAction(.edit, on: item)
                }
            }
        } else if details.isWork {
            // No copy on the device yet, so nothing for Apple Calendar to open.
            CardNote(text: "Holds never changes work meetings. It only adds blocks.")
        } else if item.move != nil {
            GroupCard {
                ActionRow(title: "Edit…") { model.openEditor(for: item, back: details) }
                RowDivider()
                ActionRow(title: "Move 15 minutes later") { model.detailsAction(.moveLater(minutes: 15), on: item) }
                RowDivider()
                ActionRow(title: "Delete", color: DetailsInk.delete) { model.detailsAction(.delete, on: item) }
            }
        } else {
            GroupCard(note: details.lockedNote) {
                ActionRow(title: "Open in Calendar", chevron: true) { model.openInCalendar(item) }
            }
        }
    }
}

/// The colour bar, title, date and the block status.
private struct TitleBlock: View {
    let details: EventDetails
    /// Build 10A.2: "Invitation · not answered yet" when Google knows the meeting.
    var statusLine: String? = nil

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            RoundedRectangle(cornerRadius: 2)
                .fill(details.isWork ? HoldsPalette.work(.dark).bar : HoldsPalette.hold(.dark).bar)
                .frame(width: 4)
            VStack(alignment: .leading, spacing: 4) {
                Text(details.title)
                    .font(.system(size: 24, weight: .semibold))
                    .tracking(-0.36)
                    .fixedSize(horizontal: false, vertical: true)
                Text(details.dateLine)
                    .font(.system(size: 15))
                    .foregroundStyle(DetailsInk.secondary)
                status
                if let statusLine, !details.isWork {
                    Text(statusLine)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(DetailsInk.work)
                }
            }
            Spacer(minLength: 0)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private var status: some View {
        switch details.item.kind {
        case .work:
            Text(statusLine ?? "Work meeting")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(DetailsInk.work)
                .contentTransition(.opacity)
                .animation(AnswerLook.change, value: statusLine)
        case .personal(.blocked):
            HStack(spacing: 5) {
                Image(systemName: "lock.fill").font(.system(size: 11))
                Text("Blocked at work")
            }
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(DetailsInk.blocked)
        case .personal(.pending):
            HStack(spacing: 5) {
                Image(systemName: "clock").font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(DetailsInk.pending)
                Text("Not blocked yet")
            }
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(DetailsInk.blocked)
        case .personal(.notBlocked):
            Text("Not blocked")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(DetailsInk.secondary)
        case .personal(.plain):
            EmptyView()
        }
    }
}

/// The video call: service, address, Join and Copy link.
private struct CallCard: View {
    let call: CallLink

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "video")
                    .font(.system(size: 17))
                    .foregroundStyle(Tone.link)
                    .frame(width: 20, height: 20)
                VStack(alignment: .leading, spacing: 1) {
                    Text(call.service)
                        .font(.system(size: 17))
                    Text(call.displayText)
                        .font(.system(size: 13))
                        .foregroundStyle(DetailsInk.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            HStack(spacing: 8) {
                Button("Join") { UIApplication.shared.open(call.url) }
                    .buttonStyle(CallButtonStyle(primary: true))
                Button("Copy link") {
                    UIPasteboard.general.url = call.url
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                }
                .buttonStyle(CallButtonStyle(primary: false))
            }
        }
        .padding(.horizontal, Space.card)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
    }
}

/// Join: the matte sage of the main button. Copy link: glass.
private struct CallButtonStyle: ButtonStyle {
    let primary: Bool

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        configuration.label
            .font(.system(size: 16, weight: .medium))
            .foregroundStyle(primary ? Tone.onSage : Ink.primary)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background {
                if primary {
                    shape.fill(LinearGradient(colors: [HoldsPalette.rgb(69, 97, 93), HoldsPalette.rgb(48, 68, 66)],
                                              startPoint: .top, endPoint: .bottom))
                        .overlay(shape.strokeBorder(LinearGradient(
                            colors: [HoldsPalette.rgb(170, 220, 208, 0.38), .clear],
                            startPoint: .top, endPoint: .center), lineWidth: 0.5))
                } else {
                    shape.fill(LinearGradient(colors: [Ink.glass(0.13), Ink.glass(0.07)],
                                              startPoint: .top, endPoint: .bottom))
                        .overlay(shape.strokeBorder(LinearGradient(
                            colors: [Ink.veil(0.16), .clear],
                            startPoint: .top, endPoint: .center), lineWidth: 0.5))
                }
            }
            .opacity(configuration.isPressed ? 0.75 : 1)
            .contentShape(shape)
    }
}

/// Build 10A.2 (mockup S10dAnswers): Accept, Maybe, Decline on iPhone.
/// The colours cross-fade instead of jumping, a tap sinks the button a
/// little, and the label keeps one weight so the text never shifts.
private struct AnswerButtonStyle: ButtonStyle {
    let look: AnswerLook

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        let coloured = look.isColoured
        let sunk = look == .maybe
        let edge = { (alpha: Double) in
            LinearGradient(colors: [Color.white.opacity(alpha), .clear], startPoint: .top, endPoint: .center)
        }
        ZStack {
            configuration.label.foregroundStyle(Ink.primary).opacity(coloured ? 0 : 1)
            configuration.label.foregroundStyle(look == .going ? Tone.onSage : Color.white).opacity(coloured ? 1 : 0)
        }
        .font(.system(size: 16, weight: .medium))
        .frame(maxWidth: .infinity, minHeight: 44)
        .background {
            ZStack {
                shape.fill(LinearGradient(colors: [Ink.glass(0.13), Ink.glass(0.07)], startPoint: .top, endPoint: .bottom))
                    .overlay(shape.strokeBorder(LinearGradient(colors: [Ink.veil(0.16), .clear],
                                                               startPoint: .top, endPoint: .center), lineWidth: 0.5))
                    .opacity(sunk || coloured ? 0 : 1)
                // Maybe: the same button, pressed in, with a shade on the top edge.
                shape.fill(LinearGradient(
                    colors: [HoldsPalette.adaptive(dark: Color.black.opacity(0.34), light: Color.black.opacity(0.10)),
                             HoldsPalette.adaptive(dark: Color.black.opacity(0.22), light: Color.black.opacity(0.05))],
                    startPoint: .top, endPoint: .bottom))
                    .overlay(shape.strokeBorder(LinearGradient(
                        colors: [HoldsPalette.adaptive(dark: Color.black.opacity(0.5), light: Color.black.opacity(0.18)), .clear],
                        startPoint: .top, endPoint: .center), lineWidth: 2.5))
                    .opacity(sunk ? 1 : 0)
                shape.fill(LinearGradient(colors: [HoldsPalette.rgb(69, 97, 93), HoldsPalette.rgb(48, 68, 66)],
                                          startPoint: .top, endPoint: .bottom))
                    .overlay(shape.strokeBorder(LinearGradient(colors: [HoldsPalette.rgb(170, 220, 208, 0.38), .clear],
                                                               startPoint: .top, endPoint: .center), lineWidth: 0.5))
                    .opacity(look == .going ? 1 : 0)
                shape.fill(LinearGradient(
                    colors: [HoldsPalette.adaptive(dark: HoldsPalette.rgb(196, 98, 90), light: HoldsPalette.rgb(216, 112, 102)),
                             HoldsPalette.adaptive(dark: HoldsPalette.rgb(164, 74, 68), light: HoldsPalette.rgb(192, 88, 80))],
                    startPoint: .top, endPoint: .bottom))
                    .overlay(shape.strokeBorder(edge(0.28), lineWidth: 0.5))
                    .opacity(look == .notGoing ? 1 : 0)
                // The tap: a soft shade that comes and goes, never a flash.
                shape.fill(Color.black.opacity(configuration.isPressed ? 0.14 : 0))
            }
        }
        .scaleEffect(configuration.isPressed ? 0.97 : 1)
        .animation(AnswerLook.press, value: configuration.isPressed)
        .animation(AnswerLook.change, value: look)
        .contentShape(shape)
    }
}

/// Calendar, guests or invitation, place, notes.
private struct InfoCard: View {
    let details: EventDetails
    /// Build 10A.2: the answer is on top and under the buttons instead.
    var hidesMyStatus = false

    var body: some View {
        GroupCard {
            InfoRow(label: "Calendar", value: details.calendarTitle,
                    detail: details.accountTitle.isEmpty ? nil : details.accountTitle)
            ForEach(Array(details.guests.enumerated()), id: \.offset) { index, guest in
                RowDivider()
                InfoRow(label: index == 0 ? "Guests" : "", value: guest.name,
                        detail: guest.status.isEmpty ? nil : guest.status)
            }
            if let invitedBy = details.invitedBy {
                RowDivider()
                InfoRow(label: "Invited by", value: invitedBy)
            }
            if let summary = details.guestSummary {
                RowDivider()
                InfoRow(label: "Guests", value: summary)
            }
            if !hidesMyStatus, let myStatus = details.myStatus {
                RowDivider()
                InfoRow(label: "My status", value: myStatus)
            }
            if let place = details.place {
                RowDivider()
                InfoRow(label: "Place", value: place)
            }
            if let notes = details.notes {
                RowDivider()
                VStack(alignment: .leading, spacing: 4) {
                    Text("Notes")
                        .font(.system(size: 13))
                        .foregroundStyle(DetailsInk.secondary)
                    Text(notes)
                        .font(.system(size: 15))
                        .lineSpacing(2)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Space.card)
                .padding(.vertical, 14)
            }
        }
    }
}

/// A label on the left, a value with an optional line under it on the right.
private struct InfoRow: View {
    let label: String
    let value: String
    var detail: String? = nil

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Text(label)
                .font(.system(size: 17))
                .foregroundStyle(DetailsInk.secondary)
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 2) {
                Text(value)
                    .font(.system(size: 17))
                    .multilineTextAlignment(.trailing)
                if let detail {
                    Text(detail)
                        .font(.system(size: 13))
                        .foregroundStyle(DetailsInk.secondary)
                        .frame(minHeight: 16)
                }
            }
        }
        .frame(minHeight: Space.rowHeight - 2 * Space.rowBand)
        .padding(.horizontal, Space.card)
        .padding(.vertical, Space.rowBand)
    }
}

/// One tappable line in a card, 52 high.
private struct ActionRow: View {
    let title: String
    var color: Color = Tone.link
    var chevron = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack {
                Text(title)
                    .font(.system(size: 17))
                    .foregroundStyle(color)
                Spacer(minLength: 8)
                if chevron { Chevron() }
            }
            .frame(height: Space.rowHeight)
            .padding(.horizontal, Space.card)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// The arrow at the end of a row, as in Settings.
private struct Chevron: View {
    var body: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.tertiary)
    }
}

// MARK: 2 · Editor

private struct EditorScreen: View {
    let model: PhoneModel
    let draft: PlanDraft

    @State private var title: String
    @State private var start: Date
    @State private var end: Date
    @State private var calendarID: String
    /// Which wheel is open under its row, if any.
    @State private var open: Field?
    @FocusState private var titleFocused: Bool

    enum Field { case start, end }

    init(model: PhoneModel, draft: PlanDraft) {
        self.model = model
        self.draft = draft
        _title = State(initialValue: draft.title)
        _start = State(initialValue: draft.start)
        _end = State(initialValue: draft.end)
        _calendarID = State(initialValue: draft.calendarID)
    }

    private var isNew: Bool { draft.editing == nil }

    private var canSave: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && end > start
    }

    private var calendarChoices: [PhoneCalendar] {
        var choices = model.planCalendars
        if !choices.contains(where: { $0.id == calendarID }),
           let current = model.calendars.first(where: { $0.id == calendarID }) {
            choices.insert(current, at: 0)
        }
        return choices
    }

    private var calendarTitle: String {
        model.calendars.first { $0.id == calendarID }?.title ?? ""
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: blockGap) {
                GroupCard(label: "Title") {
                    TextField("Title", text: $title)
                        .font(.system(size: 17))
                        .focused($titleFocused)
                        .submitLabel(.done)
                        .padding(.horizontal, Space.card)
                        .frame(height: Space.rowHeight)
                }

                GroupCard(note: isNew
                          ? "Colleagues only ever see \(model.blockTitle)."
                          : "Saved after 10 seconds, so you can undo. Colleagues only ever see \(model.blockTitle).") {
                    TimeRow(label: "Starts", date: start, isOpen: open == .start) { toggle(.start) }
                    if open == .start {
                        WheelDatePicker(date: Binding(get: { start }, set: { setStart($0) }))
                            .frame(height: 216)
                            .padding(.horizontal, 8)
                    }
                    RowDivider()
                    TimeRow(label: "Ends", date: end, isOpen: open == .end) { toggle(.end) }
                    if open == .end {
                        WheelDatePicker(date: $end)
                            .frame(height: 216)
                            .padding(.horizontal, 8)
                    }
                    RowDivider()
                    calendarRow
                }

                GroupCard(note: "Repeat, alerts and guests open in Apple's editor. Deleting there can't be undone.") {
                    ActionRow(title: "More options in Calendar…", chevron: true) {
                        model.moreOptions(draft, title: title, start: start, end: end, calendarID: calendarID)
                    }
                }
            }
            .padding(.horizontal, Space.screen)
            .padding(.top, blockGap)
            .padding(.bottom, 30)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .background(HoldsBackground())
        .navigationTitle(isNew ? "New plan" : "Edit plan")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { model.cancelEditor(draft) }
                    .tint(Tone.link)
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(isNew ? "Add" : "Save") {
                    model.saveEditor(draft, title: title, start: start, end: end, calendarID: calendarID)
                }
                .tint(Tone.link)
                .disabled(!canSave)
            }
        }
        .onAppear {
            // A new plan starts with its name.
            if isNew { titleFocused = true }
        }
    }

    /// A single plan can go to another calendar; a repeating one keeps its own.
    @ViewBuilder
    private var calendarRow: some View {
        if draft.isRecurring || calendarChoices.count < 2 {
            HStack {
                Text("Calendar")
                    .font(.system(size: 17))
                    .foregroundStyle(DetailsInk.secondary)
                Spacer(minLength: 8)
                Text(calendarTitle)
                    .font(.system(size: 17))
            }
            .frame(height: Space.rowHeight)
            .padding(.horizontal, Space.card)
        } else {
            Menu {
                ForEach(calendarChoices) { calendar in
                    Button {
                        calendarID = calendar.id
                    } label: {
                        if calendar.id == calendarID {
                            Label(calendar.title, systemImage: "checkmark")
                        } else {
                            Text(calendar.title)
                        }
                        Text(calendar.account)
                    }
                }
            } label: {
                HStack {
                    Text("Calendar")
                        .font(.system(size: 17))
                        .foregroundStyle(DetailsInk.secondary)
                    Spacer(minLength: 8)
                    HStack(spacing: 6) {
                        Text(calendarTitle)
                            .font(.system(size: 17))
                            .foregroundStyle(Ink.primary)
                        Chevron()
                    }
                }
                .frame(height: Space.rowHeight)
                .padding(.horizontal, Space.card)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private func toggle(_ field: Field) {
        titleFocused = false
        withAnimation(.easeOut(duration: 0.2)) {
            open = open == field ? nil : field
        }
    }

    /// A new start keeps the plan's length, as in Apple Calendar.
    private func setStart(_ new: Date) {
        let length = end.timeIntervalSince(start)
        start = new
        end = new.addingTimeInterval(max(length, 5 * 60))
    }
}

/// Starts or Ends: the label, and the day over the time on the right.
private struct TimeRow: View {
    let label: String
    let date: Date
    let isOpen: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Text(label)
                    .font(.system(size: 17))
                    .foregroundStyle(DetailsInk.secondary)
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(DayText.short(date))
                        .font(.system(size: 17))
                        .foregroundStyle(isOpen ? Tone.link : Ink.primary)
                    Text(ClockText.time(date))
                        .font(.system(size: 13))
                        .foregroundStyle(isOpen ? Tone.link : DetailsInk.secondary)
                        .frame(minHeight: 16)
                }
            }
            .frame(minHeight: Space.rowHeight - 2 * Space.rowBand)
            .padding(.horizontal, Space.card)
            .padding(.vertical, Space.rowBand)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// The system date and time wheel, in 5-minute steps (decision 2026-11-25).
private struct WheelDatePicker: UIViewRepresentable {
    @Binding var date: Date

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UIDatePicker {
        let picker = UIDatePicker()
        picker.datePickerMode = .dateAndTime
        picker.preferredDatePickerStyle = .wheels
        picker.minuteInterval = 5
        // Build 6L: no fixed style. The wheel follows the sheet's light or
        // dark look; a leftover `.dark` from the dark-only theme drew white
        // digits on the light sheet.
        picker.setDate(date, animated: false)
        picker.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .valueChanged)
        picker.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return picker
    }

    func updateUIView(_ picker: UIDatePicker, context: Context) {
        context.coordinator.parent = self
        if abs(picker.date.timeIntervalSince(date)) >= 1 {
            picker.setDate(date, animated: false)
        }
    }

    final class Coordinator: NSObject {
        var parent: WheelDatePicker

        init(_ parent: WheelDatePicker) {
            self.parent = parent
        }

        @objc func changed(_ picker: UIDatePicker) {
            parent.date = picker.date
        }
    }
}
