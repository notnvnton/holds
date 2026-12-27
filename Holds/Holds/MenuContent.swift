import AppKit
import CalendarBridge
import GoogleCalendar
import HoldsUI
import SwiftUI
import SyncCore

/// The window that opens from the menu bar icon: the day at a glance.
struct MenuContent: View {
    let model: AppModel
    @Environment(\.openSettings) private var openSettings
    @Environment(\.dismiss) private var dismiss
    @State private var hostWindow: NSWindow?
    @Environment(\.colorScheme) private var scheme
    /// Which way the last day change went, so the new day slides in from that side.
    @State private var forward = true
    @State private var swipeMonitor: Any?
    @State private var swipeX: CGFloat = 0
    @State private var swipeY: CGFloat = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
                .zIndex(1)
            notice
            if !model.showsDay { gapCard }
            if model.showsDay {
                dayBar
                gapCard
                ZStack {
                    VStack(alignment: .leading, spacing: 10) {
                        summary
                        DayTimeline(
                            model: model,
                            days: [model.selectedDay],
                            items: [model.selectedDay: model.dayItems],
                            reminders: [model.selectedDay: model.reminders(on: model.selectedDay)],
                            surface: .menuBar,
                            openInWindow: { openFullWindow(on: $0) }
                        )
                            .overlay(alignment: .bottomTrailing) {
                                if let move = model.pendingMove {
                                    UndoPill(move: move) {
                                        withAnimation(.easeOut(duration: 0.15)) { model.undoMove() }
                                    }
                                    .padding(8)
                                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                                }
                            }
                            .overlay {
                                if let question = model.seriesQuestion {
                                    ZStack {
                                        Color.black.opacity(scheme == .dark ? 0.45 : 0.25)
                                        SeriesCard(question: question) { answer in
                                            withAnimation(.easeOut(duration: 0.15)) {
                                                model.answerSeries(futureEvents: answer)
                                            }
                                        }
                                    }
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                                    .transition(.opacity)
                                }
                            }
                            .animation(.easeOut(duration: 0.18), value: model.pendingMove)
                            .animation(.easeOut(duration: 0.15), value: model.seriesQuestion)
                    }
                    .id(model.selectedDay)
                    .transition(.push(from: forward ? .trailing : .leading))
                }
                .clipped()
                // Without a work calendar there is one kind of plan on screen.
                if model.hasWorkCalendar { legend }
            }
            // Build 10A.1, mockup S10Login3 (12): above the bottom row.
            if model.isCutOff {
                WorkCutOffCard(signIn: { model.signInToGoogle() }, pick: {
                    NSApp.activate()
                    openSettings()
                })
            } else if model.google.showsSignedOutCard {
                GoogleSignedOutCard { model.signInToGoogle() }
            }
            if model.showsOfflineNote {
                OfflineNote()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.07)))
                    .transition(.opacity)
            }
            Divider()
            footer
        }
        .animation(.easeInOut(duration: 0.28), value: model.showsOfflineNote)
        .animation(.easeInOut(duration: 0.28), value: model.dayGap)
        .animation(.easeInOut(duration: 0.28), value: model.setupStep)
        .padding(14)
        .frame(width: 340)
        // Stage 6, first build: the details card opens inside the panel, over
        // the dimmed day (mockup MacDetails2, screen 5).
        .overlay {
            if let details = model.details, model.detailsSurface == .menuBar {
                MenuBarDetails(model: model, details: details) {
                    withAnimation(.easeOut(duration: 0.18)) { model.startEdit(details.item, in: .menuBar) }
                }
            }
        }
        .animation(.easeOut(duration: 0.15), value: model.details)
        // Build 6D.2: a reminder's card, the same way.
        .overlay {
            if let reminder = model.reminderCard, model.detailsSurface == .menuBar {
                MenuBarReminderCard(model: model, reminder: reminder)
            }
        }
        .animation(.easeOut(duration: 0.15), value: model.reminderCard)
        .overlay {
            if let ask = model.newPlanAsk, ask.surface == .menuBar {
                NewPlanAskOverlay(model: model, ask: ask)
            }
        }
        .animation(.easeOut(duration: 0.18), value: model.newPlanAsk)
        .overlay {
            if model.quitPlace == .menu {
                QuitOverlay(model: model)
            }
        }
        .animation(.easeOut(duration: 0.18), value: model.quitPlace)
        .background(WindowReader { hostWindow = $0 })
        .onAppear {
            model.isMenuOpen = true
            // Always open on today, like Calendar's menu bar companions do.
            if model.isShowingToday {
                model.reloadDay()
            } else {
                forward = true
                model.showDay(Date())
            }
            startSwipeMonitor()
        }
        .onDisappear {
            model.isMenuOpen = false
            model.closeDetails(in: .menuBar)
            model.cancelNewPlanAsk(in: .menuBar)
            stopSwipeMonitor()
        }
    }

    /// Closes this little window and opens the big one on that day.
    private func openFullWindow(on day: Date) {
        dismiss()
        model.openWindow(on: day)
    }

    // MARK: Changing days

    private func go(by days: Int) {
        forward = days > 0
        withAnimation(.easeInOut(duration: 0.22)) { model.shiftDay(by: days) }
    }

    private func goToday() {
        forward = Date() > model.selectedDay
        withAnimation(.easeInOut(duration: 0.22)) { model.showDay(Date()) }
    }

    /// Two-finger swipe on the trackpad: left for the next day, right for the
    /// previous one, like Calendar. Vertical scrolling in the grid still works.
    private func startSwipeMonitor() {
        guard swipeMonitor == nil else { return }
        swipeMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
            MainActor.assumeIsolated { handleScroll(event) }
            return event
        }
    }

    private func stopSwipeMonitor() {
        if let swipeMonitor { NSEvent.removeMonitor(swipeMonitor) }
        swipeMonitor = nil
    }

    private func handleScroll(_ event: NSEvent) {
        // Only swipes over this window; the big window handles its own.
        guard model.showsDay, let hostWindow, event.window === hostWindow else { return }
        // Ignore the glide after the fingers leave the trackpad: one swipe, one day.
        guard event.momentumPhase.isEmpty else { return }
        switch event.phase {
        case .began:
            swipeX = 0
            swipeY = 0
        case .changed:
            swipeX += event.scrollingDeltaX
            swipeY += event.scrollingDeltaY
        case .ended:
            let x = swipeX
            let y = swipeY
            swipeX = 0
            swipeY = 0
            guard abs(x) > 40, abs(x) > abs(y) * 1.5 else { return }
            go(by: x < 0 ? 1 : -1)
        case .cancelled:
            swipeX = 0
            swipeY = 0
        default:
            break
        }
    }

    // MARK: Header

    private var header: some View {
        HStack {
            Text("Holds")
                .font(.system(size: 13, weight: .bold))
                .kerning(-0.1)
            Spacer()
            CircleIconButton(systemImage: "macwindow", label: "Open in full window") {
                openFullWindow(on: model.selectedDay)
            }
            HStack(spacing: 6) {
                if model.statusKind == .offline {
                    Text(OfflineText.label)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                        .transition(.opacity)
                }
                StatusIcon(state: model.statusKind)
            }
            .animation(.easeInOut(duration: 0.28), value: model.statusKind == .offline)
        }
    }

    // MARK: Notices

    @ViewBuilder
    private var notice: some View {
        switch model.access {
        case .unknown:
            Text("Checking calendar access…").font(.callout)
        case .denied:
            VStack(alignment: .leading, spacing: 6) {
                Text("Holds needs access to your calendars.").font(.callout)
                Button("Open Privacy Settings") { model.openPrivacySettings() }
            }
        case .granted:
            if let message = model.moveMessage {
                Text(message).font(.caption).foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let error = model.dayError {
                Text("Couldn't read the day: \(error)").font(.caption).foregroundStyle(.red)
            }
        }
    }

    @ViewBuilder private var gapCard: some View {
        if let gap = model.dayGap {
            DayGapCard(model: model, gap: gap) {
                NSApp.activate()
                openSettings()
                dismiss()
            }
            .transition(.opacity)
        } else if let step = model.setupStep {
            SetupStepCard(model: model, step: step)
                .transition(.opacity)
        }
    }

    // MARK: Day

    private var dayBar: some View {
        HStack(spacing: 6) {
            Button { go(by: -1) } label: {
                Image(systemName: "chevron.left").font(.system(size: 10, weight: .semibold)).frame(width: 22)
            }
            .accessibilityLabel("Previous day")
            Text(model.selectedDay, format: .dateTime.weekday(.abbreviated).day().month(.abbreviated))
                .font(.subheadline.weight(.semibold))
            Button { go(by: 1) } label: {
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).frame(width: 22)
            }
            .accessibilityLabel("Next day")
            Spacer()
            Button("Today") { goToday() }
                .disabled(model.isShowingToday)
        }
        .buttonStyle(HoldsButtonStyle(fill: false, compact: true))
    }

    private var summary: some View {
        let items = model.dayItems
        let blocked = items.filter { $0.kind == .personal(.blocked) }.count
        let pending = items.filter { $0.waitsForBlock() }.count
        let meetings = items.filter { $0.kind == .work && !$0.isAllDay }.count
        var parts: [String] = []
        let plain = items.filter { $0.kind == .personal(.plain) }.count
        if plain > 0 { parts.append(DayGap.plans(plain)) }
        if blocked > 0 { parts.append(Self.count(blocked, "plan", "plans") + " blocked at work") }
        if pending > 0 { parts.append(Self.count(pending, "plan", "plans") + " not blocked yet") }
        if meetings > 0 { parts.append(Self.count(meetings, "meeting", "meetings")) }
        // Without a personal calendar Holds can't know that nothing is planned.
        let unknown = parts.isEmpty && model.dayGap == .noPersonalCalendar
        let text = parts.isEmpty ? "Nothing planned" : parts.joined(separator: " · ")
        return Text(unknown ? " " : text)
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    private static func count(_ n: Int, _ one: String, _ many: String) -> String {
        "\(n) \(n == 1 ? one : many)"
    }

    private var legend: some View {
        // Build 6D: "Reminder" joins the row when reminders are on, on a
        // second line if the row is full.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                legendItems
                if hasOpenInvite { inviteLegendItem }
                if hasDeclinedInvite { declinedLegendItem }
                if model.showReminders { ReminderLegendItem() }
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 10) { legendItems }
                if hasOpenInvite || hasDeclinedInvite || model.showReminders {
                    HStack(spacing: 10) {
                        if hasOpenInvite { inviteLegendItem }
                        if hasDeclinedInvite { declinedLegendItem }
                        if model.showReminders { ReminderLegendItem() }
                    }
                }
            }
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
    }

    /// Build 10A.2: only while an invitation that day waits for an answer.
    private var hasOpenInvite: Bool {
        model.dayItems.contains { $0.kind == .work && $0.myAnswer?.isOpen == true }
    }

    private var inviteLegendItem: some View {
        legendItem(HoldsPalette.work(scheme), dashed: true, "Not answered")
    }

    /// Build 10A.2b: only while a declined invitation is on screen.
    private var hasDeclinedInvite: Bool {
        model.dayItems.contains { $0.kind == .work && $0.myAnswer == .notGoing }
    }

    private var declinedLegendItem: some View {
        legendItem(HoldsPalette.work(scheme), dashed: false, faint: true, "Not going")
    }

    @ViewBuilder private var legendItems: some View {
        legendItem(HoldsPalette.hold(scheme), dashed: false, "Blocked at work")
        legendItem(HoldsPalette.work(scheme), dashed: false, "Work")
        legendItem(HoldsPalette.hold(scheme), dashed: true, "Not blocked yet")
    }

    /// `faint`: a declined invitation (10A.2b, mockup S10fDeclined).
    private func legendItem(_ tint: HoldsPalette.Tint, dashed: Bool, faint: Bool = false, _ text: String) -> some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 2.5)
                .fill(dashed
                    ? AnyShapeStyle(Color.clear)
                    : AnyShapeStyle(LinearGradient(colors: faint ? [tint.top.opacity(0.25), tint.bottom.opacity(0.25)] : [tint.top, tint.bottom],
                                                   startPoint: .top, endPoint: .bottom)))
                .overlay(
                    RoundedRectangle(cornerRadius: 2.5)
                        .stroke(tint.bar.opacity(dashed ? 0.75 : (faint ? 0.35 : 0.6)),
                                style: StrokeStyle(lineWidth: dashed ? 1 : 0.5, dash: dashed ? [2, 2] : []))
                )
                .frame(width: 9, height: 9)
            Text(text)
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 6) {
            Button("Sync now") { model.syncNow() }
                .disabled(model.engine == nil || model.isPaused)
            Button(model.isPaused ? "Resume" : "Pause") { model.setPaused(!model.isPaused) }
                .disabled(model.engine == nil)
            // D2.1 (Anton 2026-11-28 18:32): the menu closes when Settings
            // opens, as menu bar windows do, instead of staying over it.
            Button("Settings…") {
                NSApp.activate()
                openSettings()
                dismiss()
            }
            // Build D1 (mockup S6gMacQuit, Anton 2026-11-28 17:58): Quit
            // in view, where Activity was; the log moved to Settings, Help.
            // D1.2: asks right here instead of going through the system's
            // terminate first, which took the panel's focus while the
            // question appeared, and Cancel needed several clicks (Anton's
            // recording 18:05). The system quit comes only after "Quit".
            Button("Quit") {
                withAnimation(.easeOut(duration: 0.18)) { model.askToQuit() }
            }
        }
        // One width for all four, so the row stays even and "Resume" moves nothing.
        .buttonStyle(HoldsButtonStyle(compact: true))
    }
}
