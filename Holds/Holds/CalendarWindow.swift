import AppKit
import CalendarBridge
import HoldsUI
import SwiftUI
import SyncCore

/// The big window: Day, 3 Days or Week on the same grid as the menu bar,
/// with the same moves, new plans, edits, deletes and undo; or Month
/// (build M), where a click opens the day.
struct CalendarWindow: View {
    let model: AppModel
    @Environment(\.colorScheme) private var scheme
    @Environment(\.openSettings) private var openSettings
    /// Which way the last change went, so the new days slide in from that side.
    @State private var forward = true
    @State private var swipeMonitor: Any?
    @State private var swipeX: CGFloat = 0
    @State private var swipeY: CGFloat = 0
    @State private var hostWindow: NSWindow?
    /// The event clicked in the grid, shown in the Day side panel.
    @State private var selection: DayItem?
    /// The Day side panel can be hidden with the toolbar button.
    @State private var showsPanel = true
    /// "+N" in the all-day row was clicked: every chip shows, in a column.
    @State private var allDayUnfolded = false

    private let metrics = GridMetrics()
    private let sidePadding: CGFloat = 12

    var body: some View {
        VStack(spacing: 0) {
            if let offer = model.setupOffer, !model.offersOverOwnSetup {
                // A new Mac while the iPhone's setup is in iCloud.
                Spacer()
                SetupOfferCard(model: model, setup: offer)
                    .frame(maxWidth: .infinity)
                Spacer()
            } else if model.showsDay {
                gapCard
                ZStack {
                    Group {
                        if model.windowSpan == .month {
                            MonthGrid(model: model, onOpen: { day in openDay(day) }, onEdit: { item in
                                // The editor lives in the day grid: open the day, then edit there.
                                openDay(Calendar.current.startOfDay(for: item.interval.start))
                                withAnimation(.easeOut(duration: 0.18)) { model.startEdit(item, in: .window) }
                            })
                        } else {
                            VStack(spacing: 0) {
                                dayHeader
                                DayTimeline(
                                    model: model,
                                    days: model.windowDays,
                                    items: model.windowItems,
                                    reminders: Dictionary(model.windowDays.map { ($0, model.reminders(on: $0)) }, uniquingKeysWith: { first, _ in first }),
                                    surface: .window,
                                    viewportHeight: nil,
                                    showsAllDay: false,
                                    onSelect: { selection = $0 }
                                )
                                .padding(.horizontal, sidePadding)
                                .padding(.bottom, 8)
                            }
                        }
                    }
                    // A day opened from Month or Week slides in like any other
                    // change of days, 0.22 s.
                    .id(model.windowDays.first)
                    .transition(.push(from: forward ? .trailing : .leading))
                }
                .clipped()
                .onChange(of: model.windowDays) { _, _ in allDayUnfolded = false }
                .overlay(alignment: .bottomTrailing) {
                    if let move = model.pendingMove {
                        UndoPill(move: move) {
                            withAnimation(.easeOut(duration: 0.15)) { model.undoMove() }
                        }
                        .padding(20)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                    }
                }
                .overlay {
                    if let question = model.seriesQuestion {
                        ZStack {
                            Color.black.opacity(scheme == .dark ? 0.35 : 0.18)
                            SeriesCard(question: question) { answer in
                                withAnimation(.easeOut(duration: 0.15)) {
                                    model.answerSeries(futureEvents: answer)
                                }
                            }
                        }
                        .transition(.opacity)
                    }
                }
                .overlay {
                    if let ask = model.newPlanAsk, ask.surface == .window {
                        NewPlanAskOverlay(model: model, ask: ask)
                    }
                }
                .animation(.easeOut(duration: 0.18), value: model.pendingMove)
                .animation(.easeOut(duration: 0.15), value: model.seriesQuestion)
                .animation(.easeOut(duration: 0.18), value: model.newPlanAsk)
                Divider()
                footer
            } else {
                gapCard
                Spacer()
                if model.access == .denied {
                    Text("Holds needs access to your calendars.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Button("Open Privacy Settings") { model.openPrivacySettings() }
                        .padding(.top, 8)
                    Spacer()
                }
            }
        }
        .animation(.easeInOut(duration: 0.28), value: model.dayGap)
        .animation(.easeInOut(duration: 0.28), value: model.setupStep)
        // Build 6G: "Use your iPhone setup?" on a Mac set up before 6G.
        .sheet(item: Binding(get: { model.offersOverOwnSetup ? model.setupOffer : nil }, set: { _ in })) { offer in
            SetupOfferCard(model: model, setup: offer)
                .frame(width: 440)
        }
        .overlay {
            if model.quitPlace == .window {
                QuitOverlay(model: model)
            }
        }
        .animation(.easeOut(duration: 0.18), value: model.quitPlace)
        .overlay(alignment: .bottom) {
            if model.showsOfflineNote {
                OfflineNote()
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
                    .shadow(color: .black.opacity(0.2), radius: 8, y: 3)
                    .padding(.bottom, 44)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .animation(.easeInOut(duration: 0.28), value: model.showsOfflineNote)
        // The system's own right panel, like Calendar's: only in Day, where
        // there is room. 3 Days and Week need the full width.
        .inspector(isPresented: Binding(
            get: { model.windowSpan == .day && showsPanel && model.showsDay },
            set: { showsPanel = $0 }
        )) {
            DayPanel(model: model, item: currentSelection) { day in
                forward = day > (model.windowDays.first ?? day)
                withAnimation(.easeInOut(duration: 0.22)) { model.showWindowDay(day) }
            }
            .inspectorColumnWidth(min: 260, ideal: 300, max: 360)
        }
        // Drawn by the system in the window's title bar, with its material
        // and controls, instead of a bar of our own.
        .navigationTitle(title)
        .toolbar { toolbarContent }
        .frame(minWidth: 760, minHeight: 520)
        .background(WindowReader { hostWindow = $0 })
        .onAppear { startSwipeMonitor() }
        .onDisappear { stopSwipeMonitor() }
    }

    /// The selected event as it is now, after reloads and edits.
    private var currentSelection: DayItem? {
        guard let selection else { return nil }
        let items = model.windowDays.flatMap { model.windowItems[$0] ?? [] }
        if let info = selection.move {
            return items.first { $0.move?.eventID == info.eventID && $0.move?.occurrenceStart == info.occurrenceStart }
        }
        return items.first { $0.title == selection.title && $0.interval == selection.interval }
    }

    // MARK: Toolbar

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            Picker("View", selection: Binding(
                get: { model.windowSpan },
                set: { span in withAnimation(.easeInOut(duration: 0.2)) { model.setWindowSpan(span) } }
            )) {
                ForEach(WindowSpan.allCases) { span in
                    Text(span.rawValue).tag(span)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
        ToolbarItemGroup(placement: .primaryAction) {
            ControlGroup {
                Button { go(by: -1) } label: {
                    Label("Previous", systemImage: "chevron.left")
                }
                Button("Today") { goToday() }
                    .disabled(model.windowShowsToday)
                Button { go(by: 1) } label: {
                    Label("Next", systemImage: "chevron.right")
                }
            }
            // A real toolbar button, so the system sizes it like its
            // neighbours and shows its own tooltip. A click syncs now; the
            // orange gear opens Settings, as on the iPhone (6V.1).
            Button {
                if model.statusKind.isSetUp {
                    NSApp.activate()
                    openSettings()
                } else {
                    model.syncNow()
                }
            } label: {
                HStack(spacing: 6) {
                    if model.statusKind == .offline {
                        Text(OfflineText.label)
                            .foregroundStyle(.secondary)
                    }
                    StatusIcon(state: model.statusKind, customTooltip: false)
                }
            }
            .help(StatusIcon.text(for: model.statusKind)
                  + (model.statusKind.isSetUp ? "" : " Click to sync now."))
            .accessibilityLabel(StatusIcon.text(for: model.statusKind))
            if model.windowSpan == .day {
                Button { withAnimation { showsPanel.toggle() } } label: {
                    Label("Details", systemImage: "sidebar.right")
                }
                .help("Show or hide the details")
            }
        }
    }

    private var title: String {
        if model.windowSpan == .month {
            return model.windowMonth.formatted(.dateTime.month(.wide).year())
        }
        let days = model.windowDays
        guard let first = days.first, let last = days.last else { return "" }
        if days.count == 1 {
            return first.formatted(.dateTime.weekday(.wide).day().month(.wide).year())
        }
        let calendar = Calendar.current
        if calendar.isDate(first, equalTo: last, toGranularity: .month) {
            return "\(calendar.component(.day, from: first)) – "
                + last.formatted(.dateTime.day().month(.wide).year())
        }
        if calendar.isDate(first, equalTo: last, toGranularity: .year) {
            return first.formatted(.dateTime.day().month(.abbreviated)) + " – "
                + last.formatted(.dateTime.day().month(.abbreviated).year())
        }
        return first.formatted(.dateTime.day().month(.abbreviated).year()) + " – "
            + last.formatted(.dateTime.day().month(.abbreviated).year())
    }

    // MARK: Day header

    /// Weekday and date over each column, then where the person works that
    /// day and the day's all-day events, each on its own line (mockup
    /// S10nStripViews, variant B). Clicking a day in 3 Days or Week opens
    /// it as a single day.
    private var dayHeader: some View {
        let days = model.windowDays
        let allDay = days.map { day in (model.windowItems[day] ?? []).filter(\.isAllDay) }
        let places = days.map { model.places(on: $0) }
        let hasAllDay = allDay.contains { !$0.isEmpty }
        let hasPlaces = places.contains { !$0.isEmpty }
        let fit = AllDayFit.chips(days: days.count)
        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                Color.clear.frame(width: metrics.labelWidth + metrics.gap)
                ForEach(days, id: \.self) { day in
                    DayHeaderCell(day: day, isSingle: days.count == 1) {
                        guard days.count > 1 else { return }
                        openDay(day)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .frame(height: 38)
            if hasAllDay || hasPlaces {
                HStack(alignment: .top, spacing: 0) {
                    VStack(alignment: .trailing, spacing: Self.stripSpacing) {
                        if hasPlaces { Color.clear.frame(height: Self.stripLine) }
                        if hasAllDay {
                            Text("all-day")
                                .font(.system(size: 9.5))
                                .foregroundStyle(.tertiary)
                                .frame(height: Self.stripLine)
                        }
                    }
                    .frame(width: metrics.labelWidth, alignment: .trailing)
                    .padding(.trailing, metrics.gap)
                    ForEach(Array(days.enumerated()), id: \.element) { index, day in
                        VStack(alignment: .leading, spacing: Self.stripSpacing) {
                            if hasPlaces {
                                PlaceLine(places: places[index], day: day,
                                          iconsOnly: days.count > 1 && places[index].count > 1)
                                    .frame(height: Self.stripLine, alignment: .leading)
                            }
                            if hasAllDay {
                                allDayChips(allDay[index], fit: fit)
                            }
                        }
                        .padding(.leading, 4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(.vertical, 4)
            }
        }
        // Inside the side padding, like the grid below: a chip's x here is
        // its x in the grid, where its card is drawn.
        .coordinateSpace(.named(AllDayChipFrames.space))
        .padding(.horizontal, sidePadding)
        .padding(.bottom, 4)
    }

    private static let stripLine: CGFloat = 17
    private static let stripSpacing: CGFloat = 4

    /// One day's all-day chips in a row; those that don't fit become "+N".
    /// "+N" unfolds every day's chips into a column until the days change.
    @ViewBuilder
    private func allDayChips(_ items: [DayItem], fit: Int) -> some View {
        if allDayUnfolded {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in allDayButton(item) }
            }
        } else {
            let shown = items.count > fit ? Array(items.prefix(fit)) : items
            HStack(spacing: 4) {
                ForEach(Array(shown.enumerated()), id: \.offset) { _, item in allDayButton(item) }
                if items.count > shown.count {
                    Button {
                        withAnimation(.easeOut(duration: 0.2)) { allDayUnfolded = true }
                    } label: {
                        MoreChip(count: items.count - shown.count)
                    }
                    .buttonStyle(.plain)
                    .layoutPriority(1)
                }
            }
            .frame(height: Self.stripLine)
        }
    }

    private func allDayButton(_ item: DayItem) -> some View {
        Button {
            withAnimation(.easeOut(duration: 0.15)) { model.showDetails(item, in: .window) }
        } label: {
            AllDayChip(item: item)
        }
        .buttonStyle(.plain)
        .disabled(!item.hasDetails)
        .allDayChipFrame(item, on: .window, in: model.allDayFrames)
    }

    @ViewBuilder private var gapCard: some View {
        if let gap = model.dayGap {
            DayGapCard(model: model, gap: gap, wide: true) {
                NSApp.activate()
                openSettings()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .transition(.opacity)
        } else if let step = model.setupStep {
            SetupStepCard(model: model, step: step, wide: true)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .transition(.opacity)
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 14) {
            // Without a work calendar there is one kind of plan on screen.
            if model.hasWorkCalendar {
                legendItem(HoldsPalette.hold(scheme), dashed: false, "Personal, blocked at work")
                legendItem(HoldsPalette.work(scheme), dashed: false, "Work")
                legendItem(HoldsPalette.hold(scheme), dashed: true, "Not blocked yet")
            }
            // Build 10A.2: only while an invitation on screen waits for an answer.
            if hasOpenInvite { legendItem(HoldsPalette.work(scheme), dashed: true, "Not answered") }
            if hasDeclinedInvite { legendItem(HoldsPalette.work(scheme), dashed: false, faint: true, "Not going") }
            if model.showReminders { ReminderLegendItem() }
            if let message = model.moveMessage ?? model.windowError {
                Text(message)
                    .foregroundStyle(HoldsPalette.deleteRed)
                    .lineLimit(1)
            }
            Spacer()
            Text(model.windowSpan == .month ? "Click a plan for details · Click a day to open it" : summary)
        }
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 16)
        .frame(height: 30)
    }

    private var hasOpenInvite: Bool {
        model.windowDays.contains { day in
            (model.windowItems[day] ?? []).contains { $0.kind == .work && $0.myAnswer?.isOpen == true }
        }
    }

    /// Build 10A.2b: only while a declined invitation is on screen.
    private var hasDeclinedInvite: Bool {
        model.windowDays.contains { day in
            (model.windowItems[day] ?? []).contains { $0.kind == .work && $0.myAnswer == .notGoing }
        }
    }

    private var summary: String {
        let items = model.windowDays.flatMap { model.windowItems[$0] ?? [] }
        let blocked = items.filter { $0.kind == .personal(.blocked) }.count
        let pending = items.filter { $0.waitsForBlock() }.count
        let meetings = items.filter { $0.kind == .work && !$0.isAllDay }.count
        var parts: [String] = []
        let plain = items.filter { $0.kind == .personal(.plain) }.count
        if plain > 0 { parts.append(DayGap.plans(plain)) }
        if blocked > 0 { parts.append("\(blocked) \(blocked == 1 ? "plan" : "plans") blocked") }
        if pending > 0 { parts.append("\(pending) not blocked yet") }
        if meetings > 0 { parts.append("\(meetings) \(meetings == 1 ? "meeting" : "meetings")") }
        // Without a personal calendar Holds can't know that nothing is planned.
        if parts.isEmpty, model.dayGap == .noPersonalCalendar { return "" }
        return parts.isEmpty ? "Nothing planned" : parts.joined(separator: " · ")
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

    // MARK: Changing days

    /// A day from Month, or from the header of 3 Days and Week, as Day.
    private func openDay(_ day: Date) {
        forward = true
        withAnimation(.easeInOut(duration: 0.22)) { model.showWindowDay(day, span: .day) }
    }

    private func go(by steps: Int) {
        forward = steps > 0
        withAnimation(.easeInOut(duration: 0.22)) { model.shiftWindow(by: steps) }
    }

    private func goToday() {
        forward = Date() > (model.windowDays.first ?? Date())
        withAnimation(.easeInOut(duration: 0.22)) { model.showWindowDay(Date()) }
    }

    /// Two-finger swipe, only inside this window: left for later, right for earlier.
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
        guard model.showsDay, let hostWindow, event.window === hostWindow else { return }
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
}

private struct DayHeaderCell: View {
    let day: Date
    let isSingle: Bool
    let onOpen: () -> Void
    @State private var hovering = false

    var body: some View {
        let today = Calendar.current.isDateInToday(day)
        HStack(spacing: 6) {
            Text(day, format: .dateTime.weekday(isSingle ? .wide : .abbreviated))
                .font(.system(size: 13))
                .foregroundStyle(today ? .primary : .secondary)
            Text(day, format: .dateTime.day())
                .font(.system(size: 13, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(today ? Color.white : Color.primary)
                .frame(minWidth: 24, minHeight: 24)
                .background {
                    if today {
                        Circle().fill(LinearGradient(
                            colors: [HoldsPalette.rgb(111, 168, 153), HoldsPalette.rgb(84, 138, 125)],
                            startPoint: .top, endPoint: .bottom))
                    }
                }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(Color.primary.opacity(hovering && !isSingle ? 0.06 : 0))
        )
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(perform: onOpen)
        .accessibilityAddTraits(isSingle ? [] : .isButton)
        .animation(.easeOut(duration: 0.12), value: hovering)
    }
}

/// The Day view's right side: a small month to jump around, then the
/// selected event with what Holds did with it, or the day's summary.
private struct DayPanel: View {
    let model: AppModel
    let item: DayItem?
    let onPick: (Date) -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                MiniMonth(
                    month: model.panelMonth,
                    selected: model.windowAnchor,
                    marked: model.monthMarks,
                    calendar: model.weekCalendar,
                    onPick: onPick,
                    onShift: { model.shiftPanelMonth(by: $0) }
                )
                if let item {
                    PanelEventCard(model: model, item: item)
                        .id(item.title + "\(item.interval.start)")
                        .transition(.opacity)
                } else {
                    Text(daySummary + (model.hasWorkCalendar ? "\nClick a plan to see what Holds did with it." : "\nClick a plan for details."))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .animation(.easeOut(duration: 0.15), value: item)
        }
    }

    private var daySummary: String {
        let items = model.windowItems[model.windowAnchor] ?? []
        let blocked = items.filter { $0.kind == .personal(.blocked) }.count
        let pending = items.filter { $0.waitsForBlock() }.count
        let meetings = items.filter { $0.kind == .work && !$0.isAllDay }.count
        var parts: [String] = []
        let plain = items.filter { $0.kind == .personal(.plain) }.count
        if plain > 0 { parts.append(DayGap.plans(plain)) }
        if blocked > 0 { parts.append("\(blocked) \(blocked == 1 ? "plan" : "plans") blocked at work") }
        if pending > 0 { parts.append("\(pending) not blocked yet") }
        if meetings > 0 { parts.append("\(meetings) \(meetings == 1 ? "meeting" : "meetings")") }
        if parts.isEmpty, model.dayGap == .noPersonalCalendar { return model.dayGap?.title ?? "" }
        return parts.isEmpty ? "Nothing planned." : parts.joined(separator: ", ") + "."
    }
}

/// The selected event in the Day panel (kept as it was, Anton 2026-11-28).
private struct PanelEventCard: View {
    let model: AppModel
    let item: DayItem
    @Environment(\.colorScheme) private var scheme

    private var tint: HoldsPalette.Tint {
        item.kind == .work ? HoldsPalette.work(scheme) : HoldsPalette.hold(scheme)
    }

    private var atWork: (text: String, symbol: String?) {
        switch item.kind {
        case .work: return ("Work meeting", nil)
        case .personal(.blocked): return ("Blocked as “\(model.blockTitle)”", "lock.fill")
        case .personal(.pending):
            return item.isPast()
                ? ("Past: Holds blocks only upcoming plans", nil)
                : ("Not blocked yet", "clock")
        case .personal(.notBlocked): return ("Not blocked, by a rule in Settings", "minus.circle")
        case .personal(.plain): return ("No work calendar picked", nil)
        }
    }

    private var when: String {
        if item.isAllDay {
            return item.interval.start.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)) + " · all day"
        }
        let day = item.interval.start.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        return day + " · " + DayTimeline.range(item.interval)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 8) {
                RoundedRectangle(cornerRadius: 2).fill(tint.bar).frame(width: 4, height: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title.isEmpty ? "(No title)" : item.title)
                        .font(.system(size: 14, weight: .bold))
                        .fixedSize(horizontal: false, vertical: true)
                    Text(when)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.bottom, 10)
            if let calendar = model.calendarTitle(for: item) {
                detailRow("Calendar") { Text(calendar) }
            }
            detailRow("At work") {
                HStack(spacing: 4) {
                    if let symbol = atWork.symbol {
                        Image(systemName: symbol).font(.system(size: 9, weight: .semibold))
                    }
                    Text(atWork.text)
                }
                .foregroundStyle(item.kind == .work ? Color.primary : tint.title)
            }
            if let info = item.move {
                detailRow("Repeats") {
                    if info.isDetached {
                        // Moved or changed on its own: still part of its series.
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Yes")
                            Text("This one was changed separately")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        Text(info.isRecurring ? "Yes" : "No")
                    }
                }
            }
            if item.move != nil {
                Button("Edit…") { withAnimation(.easeOut(duration: 0.18)) { model.startEdit(item, in: .window) } }
                    .buttonStyle(HoldsButtonStyle())
                    .padding(.top, 12)
                Button { model.requestDelete(item) } label: {
                    Text("Delete plan")
                        .font(.system(size: 12))
                        .foregroundStyle(HoldsPalette.deleteRed)
                        .frame(maxWidth: .infinity, minHeight: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.top, 6)
            } else {
                if item.kind == .work, item.ref != nil {
                    Button("Edit in work calendar") { model.openInCalendar(item) }
                        .buttonStyle(HoldsButtonStyle())
                        .padding(.top, 12)
                }
                Text(item.kind != .work
                     ? "Holds can't change this plan: it has invitees or its calendar is read-only."
                     : item.ref != nil
                     ? "Opens Apple Calendar. Holds never changes work meetings, it only adds blocks."
                     : "Holds never changes work meetings. It only adds blocks.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 8)
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(scheme == .dark ? Color.white.opacity(0.06) : Color.white)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.primary.opacity(scheme == .dark ? 0.1 : 0.08), lineWidth: 0.5)
        )
        .shadow(color: .black.opacity(scheme == .dark ? 0 : 0.05), radius: 3, y: 1)
    }

    private func detailRow<Value: View>(_ label: String, @ViewBuilder value: () -> Value) -> some View {
        VStack(spacing: 0) {
            Divider().opacity(0.6)
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(label)
                    .foregroundStyle(.secondary)
                    .frame(width: 70, alignment: .leading)
                value()
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .font(.system(size: 12))
            .padding(.vertical, 7)
        }
    }
}

/// "Quit Holds?", shared by the big window and the menu bar. Build D1.3
/// (Anton 2026-11-28 18:09: the menu "must not change its tint"): no
/// frosted, dimmed layer under the card any more, the window keeps its
/// look, as behind a macOS sheet. The card is opaque with its own shadow.
/// An all but invisible layer still takes the clicks around the card.
struct QuitOverlay: View {
    let model: AppModel

    var body: some View {
        ZStack {
            Color.black.opacity(0.001)
            QuitCard(onQuit: { model.confirmQuit() }, onCancel: {
                withAnimation(.easeOut(duration: 0.18)) { model.cancelQuit() }
            })
            .transition(.opacity.combined(with: .scale(scale: 0.97)))
        }
        .transition(.opacity)
    }
}

/// Reports the window a view lives in, so event monitors can ignore other windows.
struct WindowReader: NSViewRepresentable {
    let onWindow: (NSWindow?) -> Void

    func makeNSView(context: Context) -> ReaderView {
        let view = ReaderView()
        view.onWindow = onWindow
        return view
    }

    func updateNSView(_ nsView: ReaderView, context: Context) {}

    final class ReaderView: NSView {
        var onWindow: ((NSWindow?) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let window = self.window
            DispatchQueue.main.async { [weak self] in self?.onWindow?(window) }
        }
    }
}
