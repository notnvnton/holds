import CalendarBridge
import HoldsUI
import SwiftUI
import SyncCore

/// First launch, five steps, as in the v2 mockups.
struct OnboardingView: View {
    @Bindable var model: PhoneModel

    private let stepTransition = AnyTransition.asymmetric(
        insertion: .opacity.combined(with: .offset(x: 28)),
        removal: .opacity.combined(with: .offset(x: -28))
    )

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
            case .preview: PreviewStep(model: model).transition(stepTransition)
            case .done: DoneStep(model: model).transition(stepTransition)
            }
        }
        .animation(.smooth(duration: 0.4), value: model.step)
        .animation(.smooth(duration: 0.4), value: model.setupOffer == nil)
    }
}

/// Scrolling content with the main button pinned at the bottom.
struct OnboardingPage<Content: View>: View {
    let button: String
    var enabled = true
    var busy = false
    var note: String? = nil
    var back: (() -> Void)? = nil
    /// "Back" in onboarding, "None of these" in the source question (6V).
    var backTitle = "Back"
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
                if let back {
                    Button(backTitle, action: back)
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
            back: { model.isOnboarded ? model.postponeSetupOffer() : model.startFresh() },
            backTitle: model.isOnboarded ? SetupText.laterButton : SetupText.freshButton,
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
                    if model.access == .full { model.step = .work }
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
        OnboardingPage(button: "Continue", enabled: model.targetCalendar != nil, action: {
            model.step = .personal
        }) {
            StepHeader(
                step: "Step 1 of 3",
                title: "Where do colleagues check if you're free?",
                text: "Pick the main calendar of your work account. It's the only one colleagues can see. Holds adds its blocks there and never touches anything else."
            )
            GroupCard(
                label: "Calendars on this iPhone",
                note: model.targetCalendar != nil && !model.isTestTarget
                    ? "Test mode: until stage 7 Holds writes only to “\(PhoneModel.testCalendarTitle)”. With this choice it only shows what it would do."
                    : nil,
                noteColor: HoldsPalette.amber
            ) {
                CalendarChecklist(
                    calendars: model.targetChoices,
                    isOn: { $0.id == model.targetID },
                    toggle: { model.setTarget($0.id) }
                )
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("Don't see your work calendar?")
                    .font(.system(size: 16, weight: .medium))
                Text("Holds can only use calendars this iPhone already shows. Add your work account in Settings, Apps, Calendar, Calendar Accounts, then come back.")
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(Space.card)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassCard()
        }
        .onAppear { model.preselectTestTarget() }
    }
}

// MARK: 3. Personal calendars

private struct PersonalCalendarsStep: View {
    let model: PhoneModel

    var body: some View {
        OnboardingPage(button: "Continue", enabled: !model.activeSourceIDs.isEmpty, action: {
            model.preparePreview()
            model.step = .preview
        }) {
            StepHeader(
                step: "Step 2 of 3",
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
                    toggle: { model.toggleSource($0.id) }
                )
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

// MARK: 4. Preview

private struct PreviewStep: View {
    @Bindable var model: PhoneModel

    private var buttonTitle: String {
        guard model.isTestTarget else { return "Continue in test mode" }
        let count = model.previewNewCount
        let target = model.targetCalendar?.title ?? "Work"
        return count == 0 ? "Continue" : "Add \(count) block\(count == 1 ? "" : "s") to \(target)"
    }

    var body: some View {
        OnboardingPage(
            button: buttonTitle,
            busy: model.isAdding,
            note: "Undo any time: Settings, Remove all blocks.",
            back: { model.step = .personal },
            action: { Task { await model.addBlocks() } }
        ) {
            StepHeader(
                step: "Step 3 of 3",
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
        let target = model.targetCalendar?.title ?? "your work calendar"
        guard model.isTestTarget else {
            return "Test mode: nothing was written. Holds shows what it would do in Activity."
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
