import CalendarBridge
import GoogleCalendar
import HoldsUI
import SwiftUI
import SyncCore

/// First launch, as in the v2 mockups. Build 6L (mockup S6lOnbWidget, Anton
/// 2026-11-29 12:05): a Reminders step before Preview, Back at the top left
/// of steps 1 to 4 and a swipe from the left edge, as in iOS.
struct OnboardingView: View {
    @Bindable var model: PhoneModel

    /// Forward: in from the right, out to the left. Back: the other way.
    private var stepTransition: AnyTransition {
        let side: CGFloat = model.stepBack ? -28 : 28
        return .asymmetric(
            insertion: .opacity.combined(with: .offset(x: side)),
            removal: .opacity.combined(with: .offset(x: -side))
        )
    }

    var body: some View {
        ZStack {
            switch model.step {
            case .promise:
                // Build 6G: a new iPhone while the Mac's setup is in iCloud.
                if let offer = model.setupOffer {
                    SetupOfferStep(model: model, setup: offer).transition(stepTransition)
                } else {
                    PromiseStep(model: model).transition(stepTransition)
                }
            case .work: WorkCalendarStep(model: model).transition(stepTransition)
            case .personal: PersonalCalendarsStep(model: model).transition(stepTransition)
            case .reminders: RemindersStep(model: model).transition(stepTransition)
            case .preview: PreviewStep(model: model).transition(stepTransition)
            case .done: DoneStep(model: model).transition(stepTransition)
            }
        }
        .animation(.smooth(duration: 0.4), value: model.step)
        .animation(.smooth(duration: 0.4), value: model.setupOffer == nil)
        // The swipe back: from the left edge to the right, mostly sideways.
        .simultaneousGesture(
            DragGesture(minimumDistance: 20, coordinateSpace: .global)
                .onEnded { drag in
                    guard drag.startLocation.x < 32,
                          drag.translation.width > 72,
                          abs(drag.translation.height) < drag.translation.width
                    else { return }
                    model.goBack()
                }
        )
    }
}

/// Scrolling content with the main button pinned at the bottom.
struct OnboardingPage<Content: View>: View {
    let button: String
    var enabled = true
    var busy = false
    var note: String? = nil
    /// Back at the top left (6L; until then a link under the button).
    var back: (() -> Void)? = nil
    /// The link under the button: "Not now" on the Reminders step, "Start
    /// fresh" or "Not now" on the setup offer, "None of these" in the
    /// source question (6V).
    var secondaryTitle = ""
    var secondary: (() -> Void)? = nil
    let action: () -> Void
    @ViewBuilder var content: () -> Content

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(alignment: .leading, spacing: Space.section, content: content)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Space.screen)
                    .padding(.top, 24)
                    // No space of its own at the bottom: the button block adds
                    // Space.section above the button, so the last card ends
                    // exactly Space.section above it when scrolled to the end.
                    .frame(minHeight: geometry.size.height, alignment: Alignment(horizontal: .center, vertical: .upperThird))
            }
            .scrollIndicators(.hidden)
        }
        .overlay(alignment: .top) { TopFade() }
        .safeAreaInset(edge: .top, spacing: 0) {
            if let back {
                HStack {
                    Button(action: back) {
                        HStack(spacing: 5) {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 17, weight: .semibold))
                            Text("Back")
                                .font(.system(size: 17))
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Tone.link)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, Space.screen - 6)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 16) {
                if let note {
                    Text(note)
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                }
                Button(action: action) {
                    if busy {
                        ProgressView().tint(Tone.onSage)
                    } else {
                        Text(button)
                    }
                }
                .buttonStyle(SagePrimaryButtonStyle())
                .disabled(!enabled || busy)
                if let secondary {
                    Button(secondaryTitle, action: secondary)
                        .font(.system(size: 16))
                        .foregroundStyle(Tone.link)
                        .frame(height: 44)
                        .padding(.top, -12)
                }
            }
            .padding(.horizontal, Space.screen)
            .padding(.top, Space.section)
            .padding(.bottom, 10)
            .background {
                LinearGradient(colors: [Tone.bottom.opacity(0), Tone.bottom.opacity(0.9), Tone.bottom],
                               startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.3))
                    .ignoresSafeArea(edges: .bottom)
                    .allowsHitTesting(false)
            }
        }
    }
}

struct StepHeader: View {
    let step: String
    let title: String
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(step)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Tone.sage)
            Text(title)
                .font(.system(size: 24, weight: .semibold))
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
            Text(text)
                .font(.system(size: 15))
                .lineSpacing(3)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: 0. Use your Mac setup? (build 6G, mockup S6iPhone screen 3)

/// Also the sheet over Home on an iPhone set up before build 6G, with
/// "Not now" in place of "Start fresh".
struct SetupOfferStep: View {
    let model: PhoneModel
    let setup: SharedSetup
    @State private var busy = false

    var body: some View {
        OnboardingPage(
            button: SetupText.useButton(from: setup.device),
            busy: busy,
            secondaryTitle: model.isOnboarded ? SetupText.laterButton : SetupText.freshButton,
            secondary: { model.isOnboarded ? model.postponeSetupOffer() : model.startFresh() },
            action: {
                busy = true
                Task {
                    await model.useSetupOffer()
                    busy = false
                }
            }
        ) {
            StepHeader(step: "Welcome", title: SetupText.heading(from: setup.device), text: SetupText.body(from: setup.device))
            GroupCard(label: SetupText.summaryLabel(from: setup.device), note: SetupText.summaryNote) {
                let rows = SetupText.rows(setup)
                ForEach(rows.indices, id: \.self) { index in
                    if index > 0 { RowDivider() }
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(rows[index].title)
                            .foregroundStyle(.primary)
                        Spacer(minLength: 12)
                        Text(rows[index].value)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.trailing)
                    }
                    .font(.system(size: 17))
                    .padding(.horizontal, Space.card)
                    .padding(.vertical, 11)
                    .frame(minHeight: Space.rowHeight)
                }
            }
        }
    }
}

// MARK: 1. The promise

private struct PromiseStep: View {
    let model: PhoneModel

    private let promises = [
        ("Colleagues see a placeholder.", "Not what the plan is, not where, not who it's with. Only that the time is taken."),
        ("It all happens on this iPhone.", "No server, no account to create."),
        ("Repeating plans just work.", "School run, weekly class, regular doctor's visit. Move or skip one, and only that block changes."),
        ("Your day, shown once.", "Holds lists work and personal plans together, without the doubles."),
    ]

    var body: some View {
        OnboardingPage(
            button: "Continue",
            action: {
                Task {
                    await model.requestAccess()
                    if model.access == .full { model.go(to: .work) }
                }
            }
        ) {
            HoldsMark(size: 44)
            Text("Colleagues can't see your personal plans. So they book over them.")
                .font(.system(size: 25, weight: .semibold))
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .bottom, spacing: 8) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Your calendar").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                    PairCard(title: "Dentist", detail: "Thu 15:00 to 16:00", locked: true)
                }
                Image(systemName: "arrow.right")
                    .foregroundStyle(.secondary)
                    .padding(.bottom, 15)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 10) {
                    Text("Work calendar").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                    PairCard(title: "Busy 🔒", detail: "Thu 15:00 to 16:00", colleague: true)
                }
            }
            .padding(Space.card)
            .glassCard()
            VStack(alignment: .leading, spacing: 18) {
                ForEach(promises.indices, id: \.self) { index in
                    let promise = promises[index]
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: "checkmark")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(Tone.sage)
                            .frame(width: 22)
                        (Text(promise.0).foregroundStyle(.primary).fontWeight(.medium)
                            + Text(" " + promise.1).foregroundStyle(.secondary))
                            .font(.system(size: 16))
                            .lineSpacing(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            Text("Next, iOS asks for access to your calendars. Holds needs it to read your plans and to write the blocks.")
                .font(.system(size: 13))
                .lineSpacing(2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: 2. Work calendar

private struct WorkCalendarStep: View {
    let model: PhoneModel

    var body: some View {
        OnboardingPage(button: "Continue", enabled: model.hasWorkCalendar && !model.isFindingWorkCalendar, back: { model.goBack() }, action: {
            model.go(to: .personal)
        }) {
            StepHeader(
                step: "Step 1 of 4",
                title: "Where do colleagues check if you're free?",
                text: "Pick the main calendar of your work account. It's the only one colleagues can see. Holds adds its blocks there and never touches anything else."
            )
            if model.showsAccountChoice { WorkAccountCard(model: model) }
            GroupCard(
                label: "On this iPhone",
                note: model.isFindingWorkCalendar ? WorkAccountText.finding : model.workCalendarNote
            ) {
                CalendarChecklist(
                    calendars: model.targetChoices,
                    isOn: { $0.id == model.targetID },
                    toggle: { model.setTarget($0.id) }
                )
            }
            if model.google.signedInAddress == nil {
                notHere.transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.28), value: model.google.status)
        .animation(.easeInOut(duration: 0.28), value: model.showsAccountChoice)
        .animation(.easeInOut(duration: 0.28), value: model.workCalendarNote)
        .onAppear { model.preselectTestTarget() }
    }

    private var notHere: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Don't see your work calendar?")
                .font(.system(size: 16, weight: .medium))
            if model.google.isAvailable {
                line("Sign in to your work account. Holds finds the calendar for you.")
                Button { model.signInToGoogle() } label: {
                    HStack(spacing: 8) {
                        if model.google.status == .signingIn { ProgressView() }
                        Text(WorkAccountText.signIn)
                            .font(.system(size: 16, weight: .medium))
                    }
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .background(Capsule().fill(Ink.primary.opacity(0.08)))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .foregroundStyle(Tone.link)
                .disabled(model.google.status == .signingIn)
                if let message = model.google.message {
                    Text(message).font(.system(size: 13)).foregroundStyle(HoldsPalette.deleteRed)
                        .fixedSize(horizontal: false, vertical: true)
                }
                line("No Google at work? Add your account in Settings, Apps, Calendar, Calendar Accounts, then come back.")
            } else {
                line("Holds can only use calendars this iPhone already shows. Add your work account in Settings, Apps, Calendar, Calendar Accounts, then come back.")
            }
        }
        .padding(Space.card)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
    }

    private func line(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 14))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: 3. Personal calendars

private struct PersonalCalendarsStep: View {
    let model: PhoneModel

    var body: some View {
        OnboardingPage(button: "Continue", enabled: !model.activeSourceIDs.isEmpty && !model.asksForNewPlans, back: { model.goBack() }, action: {
            model.preparePreview()
            model.go(to: .reminders)
        }) {
            StepHeader(
                step: "Step 2 of 4",
                title: "Which calendars hold your personal plans?",
                text: "Every event in these blocks the same time in \(model.targetCalendar?.title ?? "your work calendar")."
            )
            GroupCard(
                label: "Your other calendars",
                note: "\(model.targetCalendar?.title ?? "Your work calendar") isn't in this list, so it can never be copied onto itself."
            ) {
                CalendarChecklist(
                    calendars: model.sourceChoices,
                    isOn: { model.sourceIDs.contains($0.id) },
                    toggle: { calendar in
                        withAnimation(.easeInOut(duration: 0.28)) { model.toggleSource(calendar.id) }
                    }
                )
            }
            if model.showsNewPlans {
                GroupCard(label: NewPlanText.row, note: NewPlanText.laterInSettings) {
                    CalendarChecklist(
                        calendars: model.planCalendars,
                        isOn: { $0.id == model.newPlanCalendar?.id },
                        toggle: { model.chooseNewPlans($0.id) }
                    )
                }
                .transition(.opacity)
            }
            GroupCard(label: "Don't block time for") {
                SkipRules(model: model)
            }
        }
    }
}

/// The three skip rules, used in onboarding and in Settings, inside a GroupCard.
struct SkipRules: View {
    let model: PhoneModel

    var body: some View {
        Group {
            Toggle("All-day events", isOn: Binding(get: { model.skipAllDay }, set: { model.setSkip(allDay: $0) }))
                .padding(.horizontal, Space.card).frame(height: Space.rowHeight)
            RowDivider()
            Toggle("Events marked as free", isOn: Binding(get: { model.skipFree }, set: { model.setSkip(free: $0) }))
                .padding(.horizontal, Space.card).frame(height: Space.rowHeight)
            RowDivider()
            Toggle("Invitations I declined", isOn: Binding(get: { model.skipDeclined }, set: { model.setSkip(declined: $0) }))
                .padding(.horizontal, Space.card).frame(height: Space.rowHeight)
        }
        .font(.system(size: 17))
        .tint(Tone.toggle)
    }
}

// MARK: 3½. Reminders (build 6L)

/// "Show your reminders in Holds?" (wording Anton, 2026-11-29 10:42; mockup
/// S6lOnbWidget, "ok" 12:05). The Settings switch was easy to miss. "Turn on"
/// asks iOS for access; with it, a tick and Continue; refused, a line that
/// it can be turned on later in Settings. "Not now" goes on to Preview.
private struct RemindersStep: View {
    let model: PhoneModel
    @State private var busy = false

    private var refused: Bool {
        guard !model.showReminders else { return false }
        let access = CalendarBridge.remindersAccess
        return access == .denied || access == .restricted || access == .writeOnly
    }

    private var decided: Bool { model.showReminders || refused }

    var body: some View {
        OnboardingPage(
            button: decided ? "Continue" : "Turn on",
            busy: busy,
            note: "Only you see reminders. Holds never blocks time for them.",
            back: { model.goBack() },
            secondaryTitle: "Not now",
            secondary: decided ? nil : { model.go(to: .preview) },
            action: {
                if decided {
                    model.go(to: .preview)
                    return
                }
                busy = true
                Task {
                    await model.setShowReminders(true)
                    busy = false
                }
            }
        ) {
            StepHeader(
                step: "Step 3 of 4",
                title: "Show your reminders in Holds?",
                text: "Reminders with a time sit in your day next to your plans. Tick them off right here or drag one to a new time."
            )
            ReminderPreviewCard()
            if model.showReminders {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Tone.sage)
                    Text("Reminders are on")
                        .foregroundStyle(Tone.link)
                }
                .font(.system(size: 15, weight: .medium))
                .transition(.opacity)
            } else if refused {
                Text("Holds can’t see your reminders. You can turn this on later in Settings.")
                    .font(.system(size: 15))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .animation(.smooth(duration: 0.3), value: model.showReminders)
    }
}

/// A small piece of My day: a plan at 15:00 and a reminder being dragged
/// from 17:30 to 16:30, as on the mockup.
private struct ReminderPreviewCard: View {
    private let hour: CGFloat = 44

    var body: some View {
        GroupCard(note: "Your reminders in My day, next to your plans.") {
            ZStack(alignment: .topLeading) {
                ForEach(0..<4, id: \.self) { index in
                    HStack(alignment: .top, spacing: 8) {
                        Text("\(15 + index):00")
                            .font(.system(size: 11))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .frame(width: 38, alignment: .leading)
                            .offset(y: -6)
                        Rectangle().fill(Ink.hairline).frame(height: 0.5)
                    }
                    .offset(y: CGFloat(index) * hour)
                }
                PairCard(title: "Dentist", detail: "15:00 to 16:00", locked: true, compact: true)
                    .frame(height: 40)
                    .padding(.leading, 46)
                    .offset(y: 2)
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(Ink.tertiary, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    .frame(width: 190, height: 22)
                    .padding(.leading, 46)
                    .offset(y: 1.5 * hour)
                Image(systemName: "arrow.up")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Tone.sage)
                    .padding(.leading, 246)
                    .offset(y: 1.5 * hour + 20)
                reminderChip
                    .padding(.leading, 46)
                    .offset(y: 2.5 * hour)
            }
            .frame(maxWidth: .infinity, minHeight: 150, maxHeight: 150, alignment: .topLeading)
            .padding(.horizontal, Space.card)
            .padding(.top, 18)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("A reminder at 17:30 next to a plan at 15:00, dragged to a new time.")
        }
    }

    private var reminderChip: some View {
        HStack(spacing: 7) {
            Circle()
                .strokeBorder(Ink.secondary, lineWidth: 1.6)
                .frame(width: 12, height: 12)
            Text("Call the bank")
                .font(.system(size: 13, weight: .medium))
                .lineLimit(1)
            Spacer(minLength: 6)
            Text("17:30")
                .font(.system(size: 11.5))
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 8)
        .frame(width: 190, height: 24)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Ink.glass(0.10)))
        .shadow(color: .black.opacity(0.18), radius: 7, y: 6)
    }
}

// MARK: 4. Preview

private struct PreviewStep: View {
    @Bindable var model: PhoneModel

    private var buttonTitle: String {
        guard model.writesBlocks else { return "Continue" }
        let count = model.previewNewCount
        return count == 0 ? "Continue" : WorkAccountText.addBlocks(count)
    }

    var body: some View {
        OnboardingPage(
            button: buttonTitle,
            busy: model.isAdding,
            note: "Undo any time: Settings, Remove all blocks.",
            back: { model.goBack() },
            action: { Task { await model.addBlocks() } }
        ) {
            StepHeader(
                step: "Step 4 of 4",
                title: "Here's what colleagues will see",
                text: "A placeholder for the time, with no details from your calendar. Nothing has been added yet."
            )
            GroupCard(label: "Name the block anything you like") {
                TextField("Busy 🔒", text: $model.titleDraft)
                    .font(.system(size: 17))
                    .padding(.horizontal, Space.card)
                    .frame(height: Space.rowHeight)
                    .submitLabel(.done)
                    .onSubmit { model.commitTitle() }
                RowDivider()
                HStack(spacing: 10) {
                    ForEach(PhoneModel.titleChoices, id: \.self) { choice in
                        let selected = model.titleDraft == choice
                        Button(choice) { model.titleDraft = choice }
                            .font(.system(size: 15))
                            .foregroundStyle(selected ? HoldsPalette.adaptive(dark: Tone.onSage, light: HoldsPalette.rgb(27, 77, 69)) : .primary)
                            .padding(.horizontal, 14)
                            .frame(minHeight: 40)
                            .background(
                                Capsule().fill(selected
                                    ? LinearGradient(colors: [HoldsPalette.rgb(125, 189, 175, 0.42), HoldsPalette.rgb(96, 152, 141, 0.26)], startPoint: .top, endPoint: .bottom)
                                    : LinearGradient(colors: [Ink.glass(0.13), Ink.glass(0.07)], startPoint: .top, endPoint: .bottom))
                            )
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
                .padding(.horizontal, Space.card)
                .padding(.vertical, Space.rowBand)
            }
            if model.previewPairs.isEmpty {
                Text("No upcoming plans in the next \(PhoneModel.daysAhead) days. Holds adds a block as soon as you make one.")
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("You see").frame(maxWidth: .infinity, alignment: .leading)
                        Text("Colleagues see").frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    ForEach(model.previewPairs) { pair in
                        HStack(spacing: 12) {
                            PairCard(title: pair.title, detail: PairCard.span(pair.interval))
                            PairCard(title: model.titleDraft, detail: PairCard.span(pair.interval), colleague: true)
                        }
                    }
                    if model.previewCount > model.previewPairs.count {
                        Text("And \(model.previewCount - model.previewPairs.count) more in the next \(PhoneModel.daysAhead) days, repeating plans included. Move or skip one week, and only that block changes.")
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            if model.hasWorkCalendar {
                GroupCard(label: "Blocks go to") {
                    if let target = model.targetCalendar {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(target.title).font(.system(size: 17))
                            Text(target.account).font(.system(size: 13)).foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, Space.card)
                        .padding(.vertical, Space.rowBand)
                    } else if let address = model.google.signedInAddress {
                        WorkAccountRow(address: address)
                    }
                }
            }
            if let message = model.message {
                Text(message).font(.system(size: 13)).foregroundStyle(HoldsPalette.deleteRed)
            }
        }
    }
}

// MARK: 5. Done

private struct DoneStep: View {
    let model: PhoneModel
    @State private var showsPace = false
    /// Build 5D: the how-to sheets from the mockup iOnb5 and iHowTo.
    @State private var howTo: HowTo?

    private var result: String {
        let target = model.workTitle
        guard model.writesBlocks else {
            return "Choose a work calendar in Settings, and Holds starts blocking your plans there."
        }
        if model.worksOnlyInGoogle, model.addedCount == 0, model.previewNewCount > 0 {
            return "Holds couldn’t add the blocks yet. It tries again by itself while Holds is open."
        }
        if model.worksOnlyInGoogle, model.addedCount >= GoogleAccount.writesPerPass {
            return "\(model.addedCount) blocks added to \(target) so far. The rest follow while Holds is open."
        }
        guard model.addedCount > 0 else { return "Your plans are blocked in \(target). Colleagues now see that time as taken." }
        return "\(model.addedCount) block\(model.addedCount == 1 ? "" : "s") added to \(target). Colleagues now see that time as taken."
    }

    var body: some View {
        OnboardingPage(button: "Open My day", action: { model.finishOnboarding() }) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 26))
                        .foregroundStyle(Tone.ok)
                    Text("You're set").font(.system(size: 21, weight: .semibold))
                }
                Text(result)
                    .font(.system(size: 15))
                    .foregroundStyle(HoldsPalette.adaptive(dark: HoldsPalette.rgb(214, 237, 232), light: HoldsPalette.rgb(39, 84, 76)))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(Space.card)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(LinearGradient(colors: [HoldsPalette.rgb(118, 176, 163, 0.34), HoldsPalette.rgb(96, 152, 141, 0.18)],
                                         startPoint: .top, endPoint: .bottom))
            )

            VStack(alignment: .leading, spacing: 12) {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { showsPace.toggle() }
                } label: {
                    HStack {
                        Text("Blocks update on their own").font(.system(size: 16, weight: .medium)).foregroundStyle(.primary)
                        Spacer()
                        Image(systemName: showsPace ? "chevron.up" : "info.circle").foregroundStyle(Tone.link)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("How often blocks update")
                if showsPace {
                    PaceRow(title: "This iPhone", text: "When you open Holds, and in the background when iOS allows. iOS sets that pace.")
                    PaceRow(title: "With the shortcut", text: "Each time you close Calendar.")
                    PaceRow(title: "Holds on a Mac", text: "Within minutes, while the Mac is awake.")
                    Button("Set up the shortcut, 1 minute") { howTo = .shortcut }
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Tone.link)
                        .frame(minHeight: 44)
                }
            }
            .padding(.horizontal, Space.card)
            .padding(.vertical, 8)
            .glassCard()

            VStack(alignment: .leading, spacing: 16) {
                Text("Where to look at your day").font(.system(size: 17, weight: .medium))
                // As in the mockup: on the left the plan and its block side by
                // side, on the right the same plan once.
                HStack(alignment: .top, spacing: 14) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Your calendar app").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                        HStack(spacing: 4) {
                            PairCard(title: "Dentist", detail: "15:00", locked: true, compact: true)
                            PairCard(title: model.blockTitle, detail: "15:00", colleague: true, compact: true)
                        }
                        Text("Each plan next to its block.")
                            .font(.system(size: 13)).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    VStack(alignment: .leading, spacing: 8) {
                        Text("My day in Holds").font(.system(size: 12, weight: .medium)).foregroundStyle(Tone.sage)
                        PairCard(title: "Dentist", detail: "Blocked at work", locked: true, compact: true)
                        Text("Each plan once.")
                            .font(.system(size: 13)).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                Text("The block has to sit in your work calendar: it's the only place colleagues look. So other calendar apps show both. Holds folds them into one.")
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(Space.card)
            .glassCard()

            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Put My day on your Home Screen").font(.system(size: 15, weight: .medium))
                    Text("Your day at a glance, no doubles.")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Button("Add widget") { howTo = .widget }
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Tone.link)
                    .frame(minHeight: 44)
            }
            .padding(.horizontal, Space.card)
            .padding(.vertical, 10)
            .glassCard(radius: 22)
        }
        .sheet(item: $howTo) { HowToSheet(topic: $0) }
    }
}

private struct PaceRow: View {
    let title: String
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(title).font(.system(size: 14, weight: .medium)).frame(width: 104, alignment: .leading)
            Text(text).font(.system(size: 14)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.bottom, 6)
    }
}

// MARK: No access

struct NoAccessView: View {
    let model: PhoneModel

    private var text: String {
        model.access == .writeOnly
            ? "Holds can add events but can't see them. It needs Full Access to read your plans. Change it in Settings, Holds, Calendars."
            : "Holds needs Full Access to read your plans and write the blocks. Turn it on in Settings, Holds, Calendars."
    }

    var body: some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: "calendar.badge.exclamationmark")
                .font(.system(size: 54, weight: .light))
                .foregroundStyle(.secondary)
            Text(model.access == .restricted ? "Calendar access is restricted" : "Holds can't see your calendars")
                .font(.system(size: 23, weight: .semibold))
                .multilineTextAlignment(.center)
            Text(model.access == .restricted
                 ? "A profile or Screen Time limits calendar access on this iPhone. Holds can't change this."
                 : text)
                .font(.system(size: 16))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Spacer()
            Button("Open Settings") { model.openSettingsApp() }
                .buttonStyle(SagePrimaryButtonStyle())
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 16)
    }
}
