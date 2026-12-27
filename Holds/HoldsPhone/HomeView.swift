import CalendarBridge
import GoogleCalendar
import HoldsUI
import SwiftUI
import SyncCore

/// My day, as in the mockups Day, 3 Days and Month: settings and sync status
/// on top, the date and Today, the view switch, the day's summary, the grid
/// that turns a page per swipe (or the month), and the legend. A tap opens an
/// event in Holds' own details; a long press shows the event menu.
struct HomeView: View {
    @Bindable var model: PhoneModel
    @State private var state = MyDayState()
    @State private var showsSettings = false
    @State private var picksCalendar = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Button {
                    showsSettings = true
                } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 22))
                        .foregroundStyle(Tone.link)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Settings")
                Spacer()
                HStack(spacing: 0) {
                    if showsOffline {
                        Text(OfflineText.label)
                            .font(.system(size: 14))
                            .foregroundStyle(Ink.secondary)
                            .accessibilityHidden(true)
                            .transition(.opacity)
                    }
                    if needsSetup {
                        Button(SetupStep.finish) { showsSettings = true }
                            .buttonStyle(.plain)
                            .font(.system(size: 14))
                            .foregroundStyle(HoldsPalette.amber)
                            .frame(height: 44)
                            .contentShape(Rectangle())
                            // The gear beside it says the same.
                            .accessibilityHidden(true)
                            .transition(.opacity)
                    }
                    StatusButton(model: model) { showsSettings = true }
                }
                .animation(.easeInOut(duration: 0.28), value: showsOffline)
                .animation(.easeInOut(duration: 0.28), value: needsSetup)
            }
            .padding(.horizontal, -8)

            HStack(alignment: .bottom, spacing: 12) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(subtitle)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Ink.secondary)
                    Text(title)
                        .font(.system(size: 26, weight: .semibold))
                        .tracking(-0.39)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Button("Today") { state.goToday() }
                    .buttonStyle(CapsuleGlassButtonStyle())
            }
            .padding(.top, -6)

            ViewSwitch(span: state.span) { state.setSpan($0) }

            if state.span != .month, let summary {
                Text(summary)
                    .font(.system(size: 13))
                    .foregroundStyle(Ink.secondary)
            }
            if let message = model.message {
                Text(message)
                    .font(.system(size: 13))
                    .foregroundStyle(Ink.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            // Build 10A.1, mockup S10Login3 (8): until Sign In Again or Later.
            if model.isCutOff {
                WorkCutOffCard(signIn: { model.signInToGoogle() }, pick: { picksCalendar = true })
            } else if let gap = model.dayGap {
                DayGapCard(model: model, gap: gap, compact: state.span == .month) {
                    if gap == .noWorkCalendar { picksCalendar = true } else { showsSettings = true }
                }
                .transition(.opacity)
            } else if model.google.showsSignedOutCard {
                GoogleSignedOutCard(signIn: { model.signInToGoogle() }, later: { model.google.dismissCard() })
            } else if let step = model.setupStep {
                SetupStepCard(model: model, step: step, compact: state.span == .month)
                    .transition(.opacity)
            }

            if state.span == .month {
                MonthView(state: state, store: model.dayStore, calendar: model.weekCalendar,
                          showsWeekNumbers: model.showWeekNumbers) { model.perform($0, on: $1) }
                    .frame(maxHeight: .infinity, alignment: .top)
            } else {
                DayPager(state: state, store: model.dayStore, jump: state.jump,
                         perform: { model.perform($0, on: $1) },
                         create: { model.createPlan(at: $0) })
                    .padding(.horizontal, -8)
                    .frame(maxHeight: .infinity)
            }

            // Without a work calendar there is one kind of plan on screen.
            if model.hasWorkCalendar {
                Legend(showsReminders: model.showReminders)
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal, 20)
        .overlay(alignment: .bottom) {
            if model.showsOfflineNote {
                OfflineCard()
                    .padding(.horizontal, 16)
                    // The undo ring keeps its corner.
                    .padding(.bottom, model.pendingChange == nil ? 30 : 104)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .animation(.easeInOut(duration: 0.28), value: model.showsOfflineNote)
        .animation(.easeInOut(duration: 0.28), value: model.dayGap)
        .animation(.easeInOut(duration: 0.28), value: model.setupStep)
        .confirmationDialog(
            model.seriesQuestion.map { RepeatText.title($0.title, $0.repeats) } ?? "",
            // Closing the dialog may come before the tapped button's action;
            // the cancel waits a turn so a real answer always wins.
            isPresented: Binding(get: { model.seriesQuestion != nil },
                                 set: { shown in
                                     guard !shown else { return }
                                     DispatchQueue.main.async { model.answerSeries(futureEvents: nil) }
                                 }),
            titleVisibility: .visible
        ) {
            let deleting = model.seriesQuestion?.isDeleting ?? false
            Button("Only this one", role: deleting ? .destructive : nil) { model.answerSeries(futureEvents: false) }
            Button("This and all later ones", role: deleting ? .destructive : nil) {
                model.answerSeries(futureEvents: true)
            }
            Button("Cancel", role: .cancel) { model.answerSeries(futureEvents: nil) }
        } message: {
            // The same line as on Mac (mockup S10hRepeatTitle).
            if let question = model.seriesQuestion {
                Text(RepeatText.change(on: question.info.occurrenceStart, newStart: question.newStart,
                                       isEdit: question.edit != nil))
            }
        }
        .sheet(isPresented: $showsSettings) {
            PhoneSettingsView(model: model)
        }
        .sheet(isPresented: $picksCalendar) {
            NavigationStack {
                TargetPicker(model: model)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { picksCalendar = false }.tint(Tone.link)
                        }
                    }
            }
        }
        // Details and Holds' own editor, one sheet for both (build E). What
        // waits for the sheet to go runs once it is gone.
        .sheet(isPresented: Binding(get: { model.sheet != nil },
                                    set: { shown in if !shown { model.sheetWasSwipedAway() } }),
               onDismiss: { model.sheetDidClose() }) {
            EventSheetView(model: model)
        }
        // A reminder's own sheet (build 5E).
        .sheet(item: $model.reminderSheet) { reminder in
            ReminderSheet(model: model, reminder: reminder)
        }
        // Build 6V: "Which “Home” do you mean?", only while no other sheet is
        // open. Closed only by its own buttons.
        .sheet(item: Binding(
            get: { showsSettings || picksCalendar || model.sheet != nil || model.reminderSheet != nil ? nil : model.sourceQuestion },
            set: { _ in }
        )) { question in
            SourceQuestionView(model: model, question: question)
        }
        // Build 6G: "Use your Mac setup?" on an iPhone set up before 6G,
        // after the source question. Closed only by its own buttons.
        .sheet(item: Binding(
            get: { showsSettings || picksCalendar || model.sheet != nil || model.reminderSheet != nil || model.sourceQuestion != nil
                ? nil : model.setupOffer },
            set: { _ in }
        )) { offer in
            NavigationStack {
                SetupOfferStep(model: model, setup: offer)
                    .background(HoldsBackground())
                    .navigationBarTitleDisplayMode(.inline)
            }
            .interactiveDismissDisabled()
        }
    }

    /// The yellow gear alone does not say what it wants.
    private var needsSetup: Bool { !model.isConfigured || model.blocksWait }

    /// Not while paused or before the setup: those come first, as in the icon.
    private var showsOffline: Bool {
        model.connection.isOffline && model.isConfigured && !model.isPaused && !model.blocksWait && !model.isCutOff
    }

    // MARK: Header text

    private var subtitle: String {
        let calendar = Calendar.current
        if state.span == .month {
            return state.monthStart.formatted(.dateTime.year())
        }
        let days = state.days
        guard let first = days.first, let last = days.last else { return "" }
        if state.span == .threeDays {
            return "\(Self.weekday(first)) to \(Self.weekday(last))"
        }
        if calendar.isDateInToday(first) { return "Today" }
        if calendar.isDateInTomorrow(first) { return "Tomorrow" }
        if calendar.isDateInYesterday(first) { return "Yesterday" }
        let offset = calendar.dateComponents([.day], from: calendar.startOfDay(for: Date()), to: first).day ?? 0
        return offset > 0 ? "In \(offset) days" : "\(-offset) days ago"
    }

    /// "Thu, 19 Nov"; for three days "19–21 Nov" or "30 Nov–2 Dec".
    private var title: String {
        if state.span == .month {
            return state.monthStart.formatted(.dateTime.month(.wide))
        }
        let days = state.days
        guard let first = days.first, let last = days.last else { return "" }
        if state.span == .day {
            return "\(Self.weekday(first)), \(Self.dayNumber(first)) \(Self.month(first))"
        }
        if Calendar.current.isDate(first, equalTo: last, toGranularity: .month) {
            return "\(Self.dayNumber(first))–\(Self.dayNumber(last)) \(Self.month(last))"
        }
        return "\(Self.dayNumber(first)) \(Self.month(first))–\(Self.dayNumber(last)) \(Self.month(last))"
    }

    private static func weekday(_ date: Date) -> String { date.formatted(.dateTime.weekday(.abbreviated)) }
    private static func dayNumber(_ date: Date) -> String { date.formatted(.dateTime.day()) }
    private static func month(_ date: Date) -> String { date.formatted(.dateTime.month(.abbreviated)) }

    /// "2 plans blocked at work · 1 not blocked yet · 3 meetings"
    /// nil without a personal calendar: Holds can't know that nothing is planned.
    private var summary: String? {
        let items = state.days.flatMap { model.dayStore.box(for: $0).items }
        let blocked = items.filter { $0.kind == .personal(.blocked) }.count
        let pending = items.filter { $0.waitsForBlock() }.count
        let meetings = items.filter { $0.kind == .work && !$0.isAllDay }.count
        var parts: [String] = []
        let plain = items.filter { $0.kind == .personal(.plain) }.count
        if plain > 0 { parts.append(DayGap.plans(plain)) }
        if blocked > 0 { parts.append("\(blocked) \(blocked == 1 ? "plan" : "plans") blocked at work") }
        if pending > 0 { parts.append("\(pending) not blocked yet") }
        if meetings > 0 { parts.append("\(meetings) \(meetings == 1 ? "meeting" : "meetings")") }
        if parts.isEmpty, model.dayGap == .noPersonalCalendar { return nil }
        return parts.isEmpty ? "Nothing planned" : parts.joined(separator: " · ")
    }
}

/// "You’re offline" after a tap on Sync, over the day.
private struct OfflineCard: View {
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "wifi.slash")
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(Ink.secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(OfflineText.title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Ink.primary)
                Text(OfflineText.detail)
                    .font(.system(size: 13))
                    .foregroundStyle(Ink.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .shadow(color: .black.opacity(0.22), radius: 12, y: 6)
        .accessibilityElement(children: .combine)
    }
}

/// The sync status as a small circle. A tap syncs now, or opens Settings
/// when there is nothing to sync yet.
private struct StatusButton: View {
    let model: PhoneModel
    let openSettings: () -> Void
    /// A pass with nothing to do ends within one frame, so after a tap the
    /// arrows turn for a second: otherwise the tap looks ignored.
    @State private var tapped = false

    private enum Look {
        case ok, updating, paused, setup, test, offline, error(String)
    }

    private var look: Look {
        guard model.isConfigured, let engine = model.engine else { return .setup }
        if model.blocksWait { return .setup }
        if model.isPaused { return .paused }
        if model.isCutOff { return .error(WorkAccountText.cutOffTitle) }
        if model.connection.isOffline { return .offline }
        if engine.isPassing || tapped { return .updating }
        if let error = engine.lastError { return .error(error) }
        if !model.writesBlocks { return .test }
        return .ok
    }

    var body: some View {
        let look = self.look
        Button {
            switch look {
            case .setup, .paused:
                openSettings()
            case .updating:
                break
            default:
                tapped = true
                model.syncNow()
                Task {
                    try? await Task.sleep(for: .seconds(1))
                    tapped = false
                }
            }
        } label: {
            ZStack {
                Circle()
                    .fill(fill(look))
                    .overlay(Circle().strokeBorder(
                        LinearGradient(colors: [Color.white.opacity(0.35), .clear], startPoint: .top, endPoint: .center),
                        lineWidth: 0.5))
                glyph(look)
                    .foregroundStyle(.white)
            }
            .frame(width: 26, height: 26)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label(look))
    }

    private func fill(_ look: Look) -> LinearGradient {
        let colors: [Color]
        switch look {
        case .ok, .updating: colors = [HoldsPalette.rgb(111, 191, 142), HoldsPalette.rgb(78, 158, 110)]
        case .paused, .offline: colors = [HoldsPalette.rgb(150, 150, 158), HoldsPalette.rgb(120, 120, 128)]
        case .setup, .test: colors = [HoldsPalette.amber, HoldsPalette.amber.opacity(0.8)]
        case .error: colors = [HoldsPalette.deleteRed, HoldsPalette.deleteRed.opacity(0.8)]
        }
        return LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom)
    }

    @ViewBuilder
    private func glyph(_ look: Look) -> some View {
        switch look {
        case .ok: Image(systemName: "checkmark").font(.system(size: 12, weight: .bold))
        case .updating: Spinner()
        case .paused: Image(systemName: "pause.fill").font(.system(size: 10, weight: .bold))
        case .setup: Image(systemName: "gearshape.fill").font(.system(size: 13, weight: .semibold))
        case .offline: Image(systemName: "wifi.slash").font(.system(size: 12, weight: .bold))
        case .test: Image(systemName: "eye.fill").font(.system(size: 11, weight: .semibold))
        case .error: Image(systemName: "exclamationmark").font(.system(size: 13, weight: .bold))
        }
    }

    private func label(_ look: Look) -> String {
        switch look {
        case .ok:
            let last = model.engine?.lastPassAt.map { " Last updated \(ClockText.time($0))." } ?? ""
            return "Up to date.\(last) Tap to sync now"
        case .updating: return "Updating"
        case .paused: return "Paused. Tap to open Settings"
        case .setup: return "Finish setup. Tap to open Settings"
        case .offline: return OfflineText.line
        case .test: return "Test mode: nothing is written. Tap to sync now"
        case .error(let text): return "Couldn't sync: \(text). Tap to try again"
        }
    }
}

/// Two arrows turning while Holds reads the calendars. Runs only during a
/// pass, a few seconds.
private struct Spinner: View {
    @State private var turning = false

    var body: some View {
        Image(systemName: "arrow.triangle.2.circlepath")
            .font(.system(size: 12, weight: .bold))
            .rotationEffect(.degrees(turning ? 360 : 0))
            .animation(.linear(duration: 1).repeatForever(autoreverses: false), value: turning)
            .onAppear { turning = true }
    }
}

/// Day, 3 Days, Month, as in the mockups.
private struct ViewSwitch: View {
    let span: MyDayState.Span
    let select: (MyDayState.Span) -> Void

    var body: some View {
        HStack(spacing: 2) {
            segment("Day", isOn: span == .day) { select(.day) }
            segment("3 Days", isOn: span == .threeDays) { select(.threeDays) }
            segment("Month", isOn: span == .month) { select(.month) }
        }
        .padding(2)
        .background {
            let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
            // Light (build 6D): the grey track of the system segmented control.
            shape.fill(LinearGradient(colors: [Ink.veil(0.07), Ink.veil(0.04)],
                                      startPoint: .top, endPoint: .bottom))
                .overlay(shape.strokeBorder(LinearGradient(colors: [Ink.veil(0.08), .clear],
                                                           startPoint: .top, endPoint: .center), lineWidth: 0.5))
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("View")
    }

    private func segment(_ title: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Ink.primary)
                .frame(maxWidth: .infinity, minHeight: 32)
                .background {
                    if isOn {
                        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
                        shape.fill(LinearGradient(colors: [Ink.glass(0.17), Ink.glass(0.10)],
                                                  startPoint: .top, endPoint: .bottom))
                            .overlay(shape.strokeBorder(LinearGradient(colors: [Ink.veil(0.2), .clear],
                                                                       startPoint: .top, endPoint: .center),
                                                        lineWidth: 0.5))
                            .shadow(color: HoldsPalette.adaptive(dark: .black.opacity(0.3), light: .black.opacity(0.14)),
                                    radius: 1, y: 1)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// The Today button from the mockups: a small frosted capsule.
private struct CapsuleGlassButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(HoldsPalette.adaptive(dark: .white, light: HoldsPalette.rgb(47, 111, 99)))
            .padding(.horizontal, 14)
            .frame(minHeight: 34)
            .background {
                Capsule()
                    .fill(LinearGradient(colors: [Ink.glass(0.13), Ink.glass(0.07)],
                                         startPoint: .top, endPoint: .bottom))
                    .overlay(Capsule().strokeBorder(LinearGradient(colors: [Ink.veil(0.16), Ink.veil(0.08)],
                                                                   startPoint: .top, endPoint: .bottom),
                                                    lineWidth: 0.5))
                    .overlay(Capsule().fill(Ink.veil(configuration.isPressed ? 0.08 : 0)))
            }
            .contentShape(Capsule())
    }
}

/// The move or deletion counting down, as on the Mac: what happens, the
/// seconds left, and a ring that runs out around the Undo button. Nothing is
/// written to the calendar before the ring is empty.
struct UndoPill: View {
    let change: PhonePendingChange
    let undo: () -> Void
    @State private var drained = false

    private var headline: String {
        guard let newStart = change.newStart else { return "\(change.title) will be deleted" }
        if let edit = change.edit {
            // Only the time changed, with the same length: said as a move.
            let sameLength = abs(edit.end.timeIntervalSince(edit.start)
                - change.info.occurrenceEnd.timeIntervalSince(change.info.occurrenceStart)) < 1
            let onlyMoved = sameLength && edit.calendarID == nil && !edit.isRenamed
                && edit.start != change.info.occurrenceStart
            if !onlyMoved { return "\(edit.title) will be updated" }
        }
        // Another day is named too (decision 2026-11-25): "Fri, 27 Nov, 10:00 AM".
        if !Calendar.current.isDate(newStart, inSameDayAs: change.info.occurrenceStart) {
            return "\(change.title) moves to \(DayText.short(newStart)), \(ClockText.time(newStart))"
        }
        return "\(change.title) moves to \(ClockText.time(newStart))"
    }

    private var began: Date { change.deadline.addingTimeInterval(-PhoneModel.undoSeconds) }

    /// Share of the ring left when the pill appears.
    private var startFraction: CGFloat {
        CGFloat(max(change.deadline.timeIntervalSinceNow, 0) / PhoneModel.undoSeconds)
    }

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(headline)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                TimelineView(.periodic(from: began, by: 1)) { context in
                    let seconds = Int(max(change.deadline.timeIntervalSince(context.date), 0).rounded(.up))
                    Text(change.futureEvents
                         ? "This and every later one, in \(seconds) s"
                         : "In \(seconds) \(seconds == 1 ? "second" : "seconds")")
                        .font(.system(size: 12.5))
                        .foregroundStyle(HoldsPalette.rgb(235, 235, 245, 0.62))
                }
            }
            Button(action: undo) {
                ZStack {
                    Circle().stroke(Color.white.opacity(0.15), lineWidth: 3)
                    Circle()
                        .trim(from: 0, to: drained ? 0 : startFraction)
                        .stroke(Tone.sage, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Image(systemName: "arrow.uturn.backward")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.white)
                }
                .frame(width: 31, height: 31)
                .frame(width: 44, height: 44)
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Undo")
        }
        .padding(.leading, 16)
        .padding(.trailing, 2)
        .padding(.vertical, 2)
        .background(Capsule().fill(HoldsPalette.rgb(51, 51, 54)))
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.45), radius: 9, y: 6)
        .onAppear {
            withAnimation(.linear(duration: max(change.deadline.timeIntervalSinceNow, 0))) { drained = true }
        }
    }
}

/// What the three kinds of event look like.
private struct Legend: View {
    /// With reminders on, a fourth entry and a little less room (build 5E).
    var showsReminders = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: showsReminders ? 9 : 14) {
            item(HoldsPalette.hold(scheme), dashed: false, "Blocked at work")
            item(HoldsPalette.work(scheme), dashed: false, "Work")
            item(HoldsPalette.hold(scheme), dashed: true, "Not blocked yet")
            if showsReminders {
                HStack(spacing: 5) {
                    Image(systemName: "circle")
                        .font(.system(size: 10, weight: .medium))
                    Text("Reminder")
                }
            }
        }
        .font(.system(size: showsReminders ? 11.5 : 12))
        .lineLimit(1)
        .foregroundStyle(Ink.secondary)
    }

    private func item(_ tint: HoldsPalette.Tint, dashed: Bool, _ text: String) -> some View {
        HStack(spacing: 5) {
            let shape = RoundedRectangle(cornerRadius: 3)
            Group {
                if dashed {
                    shape.strokeBorder(tint.bar.opacity(0.78), style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
                } else {
                    shape.fill(LinearGradient(colors: [tint.top, tint.bottom], startPoint: .top, endPoint: .bottom))
                        .overlay(shape.strokeBorder(tint.bar, lineWidth: 0.5))
                }
            }
            .frame(width: 11, height: 11)
            Text(text)
        }
    }
}
