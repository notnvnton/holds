import AppKit
import HoldsUI
import SwiftUI
import SyncCore

/// A grid of one or more days, like a calendar's day or week view. Each
/// personal plan appears once, with its block shown as a status rather than as
/// a second event. The menu bar shows one day; the big window shows 1, 3 or 7.
struct DayTimeline: View {
    let model: AppModel
    /// Each at midnight, left to right.
    let days: [Date]
    let items: [Date: [DayItem]]
    /// Build 6D: reminders with a time, by day, drawn over the events at
    /// their time. Empty when reminders are off.
    var reminders: [Date: [ReminderItem]] = [:]
    /// Which grid this is. A new plan or an edit shows only in the grid it
    /// was started in.
    let surface: DraftSurface
    /// The height of the visible part. nil fills the space it is given.
    var viewportHeight: CGFloat? = 340
    /// The menu bar lists all-day events above the grid; the big window shows
    /// them in its own header row.
    var showsAllDay = true
    /// Set in the menu bar: "Open in full window" for the day under the pointer
    /// or the event. Without it the menus offer Apple Calendar instead.
    var openInWindow: ((Date) -> Void)? = nil
    /// Told about the event selected in the grid, for the Day side panel.
    var onSelect: ((DayItem?) -> Void)? = nil

    @Environment(\.colorScheme) private var scheme
    @State private var drag: DragState?
    /// What the pointer is over, and the press in progress. The grid itself
    /// never reads it, so moving the mouse does not rebuild the grid; only
    /// the right-click menu follows it.
    @State private var pointer = GridPointer()
    @State private var gridWidth: CGFloat = 0
    /// The event last clicked or right-clicked, drawn a little darker.
    @State private var selectedKey: String?
    @State private var rightClickMonitor: Any?
    /// Hidden for a moment on open until scrolled to the right hour, so the
    /// grid never visibly travels down from midnight.
    @State private var positioned = false
    /// The frame of the plan whose details card is open, in the grid's own
    /// coordinates (stage 6, first build).
    @State private var detailsAnchor: CGRect?
    /// "+N" in the all-day row was clicked: every chip shows, in a column.
    @State private var allDayUnfolded = false
    /// Build 6D.2: the reminders at one time unfolded from "+N", and the
    /// row a reminder's card points at.
    @State private var fold: MacFold?
    @State private var reminderAnchor: CGRect?

    /// The scroll view's own coordinates, to know which hours are on screen.
    private static let viewportSpace = "holdsGridViewport"

    private struct DragState: Equatable {
        let key: String
        let minutes: Int
        /// Build 6M.1: days to the right (or left, below 0) in 3 Days and
        /// Week, as on iPhone (build D1); `minutes` count from that day.
        var days = 0

        var isMoved: Bool { minutes != 0 || days != 0 }
    }

    /// Grid geometry, shared with iPhone and iPad later.
    private let metrics = GridMetrics()
    private var hourHeight: CGFloat { metrics.hourHeight }
    private var labelWidth: CGFloat { metrics.labelWidth }
    private var gap: CGFloat { metrics.gap }

    private func items(on day: Date) -> [DayItem] { items[day] ?? [] }
    private func reminders(on day: Date) -> [ReminderItem] { reminders[day] ?? [] }
    private var allItems: [DayItem] { days.flatMap { items(on: $0) } }

    var body: some View {
        let allDay = showsAllDay ? allItems.filter(\.isAllDay) : []
        let places = showsAllDay && days.count == 1 ? days.first.map { model.places(on: $0) } ?? [] : []
        // Build M: each day laid out once per redraw, with the ids shared
        // with iPhone (`GridEntry`), for the events and for the clicks alike.
        // Build 6P: events keep room for the reminders that meet them.
        let entries = dayEntries()

        VStack(alignment: .leading, spacing: 6) {
            if !allDay.isEmpty || !places.isEmpty {
                allDayStrip(allDay, places: places)
            }

            ScrollViewReader { proxy in
                ScrollView {
                    let columnWidth = dayWidth(total: gridWidth)
                    let hitRegions = regions(entries, columnWidth: columnWidth)
                    let reminderHits = reminderRegions(entries, columnWidth: columnWidth)
                    let moreHits = moreRegions(entries, columnWidth: columnWidth)
                    ZStack(alignment: .topLeading) {
                        // One set of mouse handlers for the whole grid. The events on
                        // top of it take no clicks: what was clicked is worked out from
                        // their frames, so a mouse move costs one check, not one per event.
                        hourGrid
                            .contentShape(Rectangle())
                            .background(
                                GeometryReader { geometry in
                                    Color.clear
                                        .onAppear { gridWidth = geometry.size.width }
                                        .onChange(of: geometry.size.width) { _, width in gridWidth = width }
                                }
                            )
                            // The last spot is kept when the pointer leaves: an open menu
                            // takes the pointer away, and its items must not change.
                            .onContinuousHover { phase in
                                guard case .active(let location) = phase else { return }
                                var current = target(at: location, in: hitRegions, reminders: reminderHits,
                                                     more: moreHits)
                                // Build 6R (Time Profiler 2026-11-30): the empty quarter hour under
                                // the pointer is kept aside, so crossing one no longer rebuilds the
                                // menu and its watchers every few points; only moving onto or off
                                // an event, a reminder or "+N" does.
                                if case .slot(let slot) = current {
                                    pointer.slot = slot
                                    current = .slot(GridSlot.anywhere)
                                }
                                if current != pointer.target { pointer.target = current }
                            }
                            .contextMenu {
                                GridMenu(pointer: pointer, model: model, surface: surface, openInWindow: openInWindow,
                                         day: { self.day(of: $0) }, start: { self.start(of: $0) },
                                         showDetails: { openDetails($0) }, showFold: { openFold($0) })
                            }
                            .gesture(pressGesture(regions: hitRegions, reminders: reminderHits, more: moreHits))
                        GeometryReader { geometry in
                            let width = dayWidth(total: geometry.size.width)
                            ForEach(Array(days.enumerated()), id: \.element) { index, day in
                                ForEach(index < entries.count ? entries[index] : []) { entry in
                                    eventView(entry, day: day, index: index, width: width)
                                }
                                moveOverlay(day: day, index: index, width: width)
                                // Reminders over the events, at their time (build 6D).
                                // Side by side when they share a time (build 6D.1).
                                let placed = MacReminderLook.layout(reminders(on: day), dayStart: day, dayIndex: index,
                                                                    dayWidth: width, metrics: metrics,
                                                                    events: index < entries.count ? entries[index] : [])
                                ForEach(placed.rows, id: \.reminder.id) { row in
                                    let move = reminderDrag(row.reminder)
                                    let dragged = move != nil
                                    MacReminderRow(reminder: row.reminder,
                                                   compact: MacReminderLook.isCompact(dayWidth: row.rect.width),
                                                   done: model.tickedReminders.contains(row.reminder.id))
                                        .frame(width: row.rect.width, height: row.rect.height)
                                        .opacity(dragged ? 0.35 : 1)
                                        .offset(x: row.rect.minX, y: row.rect.minY)
                                    // Build 6L: the reminder at its new time while dragged.
                                    // Build 6M.1: in the day the pointer is over.
                                    if let move {
                                        let rect = row.rect.offsetBy(dx: CGFloat(move.days) * width,
                                                                     dy: CGFloat(move.minutes) / 60 * hourHeight)
                                        MacReminderRow(reminder: row.reminder.moved(
                                                           to: shifted(row.reminder.due, days: move.days)
                                                               .addingTimeInterval(Double(move.minutes) * 60)),
                                                       compact: MacReminderLook.isCompact(dayWidth: rect.width),
                                                       done: false)
                                            .frame(width: rect.width, height: rect.height)
                                            .overlay {
                                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                                    .strokeBorder(Color.accentColor.opacity(0.8),
                                                                  style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                                            }
                                            .offset(x: rect.minX, y: rect.minY)
                                    }
                                }
                                ForEach(placed.more) { more in
                                    MacReminderMoreChip(text: more.text)
                                        .frame(width: more.rect.width, height: more.rect.height)
                                        .offset(x: more.rect.minX, y: more.rect.minY)
                                }
                                // Build 1.0.1: every column carries the line; it shows
                                // only while its day is today, checked each minute.
                                NowLine(dayStart: day, hourHeight: hourHeight, leading: 0)
                                    .frame(width: width + 4, alignment: .leading)
                                    .offset(x: labelWidth + gap + CGFloat(index) * width - 4)
                            }
                        }
                        .allowsHitTesting(false)
                        // "Mark as done" over the circle under the pointer. A view of
                        // its own that reads the pointer, so hovering redraws only it.
                        ReminderHoverLayer(pointer: pointer)
                            .allowsHitTesting(false)
                        // Build 6D.2: the list unfolded from "+N", over the events.
                        if let fold {
                            let list = reminders(on: fold.day).filter { fold.ids.contains($0.id) }
                            if !list.isEmpty {
                                MacReminderFold(
                                    fold: fold, reminders: list, ticked: model.tickedReminders,
                                    bounds: visibleBounds(total: gridWidth), pointer: pointer,
                                    cardOpen: model.reminderCard != nil && model.detailsSurface == surface,
                                    onTick: { reminder in
                                        withAnimation(.easeOut(duration: 0.15)) { model.tickReminder(reminder) }
                                    },
                                    onOpen: { reminder, rect in openReminderCard(reminder, anchor: rect) },
                                    onClose: { closeFold() }
                                )
                                .id("\(fold.day.timeIntervalSinceReferenceDate)|\(fold.anchor.minY)")
                            }
                        }
                        // Outside the events' container: moving the new plan does not
                        // lay the events out again.
                        DraftLayer(model: model, days: days, surface: surface, pointer: pointer,
                                   total: gridWidth, columnWidth: columnWidth)
                        // The details card. The menu bar shows it over the whole
                        // panel instead (MenuContent).
                        if surface == .window {
                            DetailsLayer(model: model, surface: surface,
                                         anchor: allDayAnchor(columnWidth: columnWidth) ?? detailsAnchor, pointer: pointer,
                                         total: gridWidth) { item in
                                fade { model.startEdit(item, in: surface) }
                            }
                            // Build 6D.2: a reminder's card, the same way.
                            if let reminder = model.reminderCard, model.detailsSurface == surface, let reminderAnchor {
                                ReminderPopover(model: model, reminder: reminder, anchor: reminderAnchor,
                                                bounds: visibleBounds(total: gridWidth))
                            }
                        }
                    }
                    .frame(height: metrics.dayHeight)
                    // Which hours are on screen, for placing the cards. Written to a
                    // field nothing draws from, so scrolling redraws nothing.
                    .background(
                        GeometryReader { geometry in
                            Color.clear.onChange(of: geometry.frame(in: .named(Self.viewportSpace)).minY,
                                                 initial: true) { _, y in
                                pointer.visibleTop = -y
                            }
                        }
                    )
                }
                .coordinateSpace(.named(Self.viewportSpace))
                .background(
                    GeometryReader { geometry in
                        Color.clear.onChange(of: geometry.size.height, initial: true) { _, height in
                            pointer.visibleHeight = height
                        }
                    }
                )
                .frame(height: viewportHeight)
                .frame(maxHeight: viewportHeight == nil ? .infinity : nil)
                .background(
                    scheme == .dark ? Color.black.opacity(0.18) : Color.white.opacity(0.55),
                    in: RoundedRectangle(cornerRadius: 8)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(Color.primary.opacity(scheme == .dark ? 0.06 : 0.07), lineWidth: 0.5)
                )
                .opacity(positioned ? 1 : 0)
                .task {
                    // Let the plans load, then jump without animation.
                    try? await Task.sleep(nanoseconds: 30_000_000)
                    var instant = Transaction()
                    instant.disablesAnimations = true
                    withTransaction(instant) { proxy.scrollTo(firstHour, anchor: .top) }
                    positioned = true
                }
                .task(id: model.meetingToShow) { await showMeeting(proxy) }
                .onAppear { startRightClickMonitor() }
                .onDisappear { stopRightClickMonitor() }
                .onChange(of: days) {
                    selectedKey = nil
                    fold = nil
                }
                // The list folds once all its reminders are done (build 6D.2).
                .onChange(of: reminders) { _, new in
                    guard let open = fold else { return }
                    if !(new[open.day] ?? []).contains(where: { open.ids.contains($0.id) }) {
                        withAnimation(.easeOut(duration: 0.15)) { fold = nil }
                    }
                }
                .animation(.easeOut(duration: 0.15), value: model.reminderCard)
                .onChange(of: selectedKey) { _, key in
                    guard let onSelect else { return }
                    onSelect(key.flatMap { key in allItems.first { selectionKey(for: $0) == key } })
                }
            }
        }
    }

    /// Hour lines and labels, weekend shading and lines between days: the
    /// shared `DayGridBackground` (build M) in the Mac look, which draws what
    /// this grid drew before. Clear rows behind it keep an id per hour for
    /// scrolling to the right one.
    private var hourGrid: some View {
        DayGridBackground(metrics: metrics, days: days, style: .mac(days: days.count))
            .background(alignment: .top) {
                VStack(spacing: 0) {
                    ForEach(0..<24, id: \.self) { hour in
                        Color.clear.frame(height: metrics.hourHeight).id(hour)
                    }
                }
            }
    }

    /// Above the grid: where the person works that day on one line, the
    /// all-day events on the next, as in the window (mockup S10nStripViews).
    /// Chips that don't fit become "+N", which unfolds them into a column
    /// until the day changes.
    private func allDayStrip(_ allDay: [DayItem], places: [WorkPlace]) -> some View {
        let fit = AllDayFit.chips(days: days.count)
        let shown = allDayUnfolded || allDay.count <= fit ? allDay : Array(allDay.prefix(fit))
        return VStack(alignment: .leading, spacing: 4) {
            if let day = days.first, !places.isEmpty {
                PlaceLine(places: places, day: day)
                    .frame(height: 17, alignment: .leading)
            }
            if !allDay.isEmpty {
                let chips = ForEach(Array(shown.enumerated()), id: \.offset) { _, item in
                    Button {
                        withAnimation(.easeOut(duration: 0.15)) { model.showDetails(item, in: surface) }
                    } label: {
                        AllDayChip(item: item)
                    }
                    .buttonStyle(.plain)
                    .disabled(!item.hasDetails)
                    .allDayChipFrame(item, on: surface, in: model.allDayFrames)
                }
                if allDayUnfolded {
                    VStack(alignment: .leading, spacing: 2) { chips }
                } else {
                    HStack(spacing: 4) {
                        chips
                        if allDay.count > shown.count {
                            Button {
                                withAnimation(.easeOut(duration: 0.2)) { allDayUnfolded = true }
                            } label: {
                                MoreChip(count: allDay.count - shown.count)
                            }
                            .buttonStyle(.plain)
                            .layoutPriority(1)
                        }
                    }
                    .frame(height: 17)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .coordinateSpace(.named(AllDayChipFrames.space))
        .onChange(of: days) { _, _ in allDayUnfolded = false }
    }

    /// An all-day event has no box in the grid: its card points at the top
    /// of its first day on screen, just under the all-day row.
    private func allDayAnchor(columnWidth: CGFloat) -> CGRect? {
        guard let item = model.details?.item, item.isAllDay, model.detailsSurface == surface else { return nil }
        let calendar = Calendar.current
        guard let index = days.firstIndex(where: { day in
            let next = calendar.date(byAdding: .day, value: 1, to: day) ?? day.addingTimeInterval(86_400)
            return item.interval.overlaps(start: day, end: next)
        }) else { return nil }
        // Under the chip that was clicked, just above what is on screen.
        // The row and the grid start at the same x, so its frame is the
        // grid's. Without one yet: the first chip of its column.
        let top = max(pointer.visibleTop, 0)
        if let chip = model.allDayFrames.frame(for: item, on: surface) {
            return CGRect(x: chip.minX, y: top - 22, width: chip.width, height: 22)
        }
        return CGRect(x: labelWidth + gap + CGFloat(index) * columnWidth + 4, y: top - 22,
                      width: min(columnWidth - 4, 120), height: 22)
    }

    private func dayWidth(total: CGFloat) -> CGFloat {
        max((total - labelWidth - gap) / CGFloat(max(days.count, 1)), 20)
    }

    /// Today: an hour before now. Otherwise an hour before the earliest plan, or 08:00.
    /// A plan opened for editing from Month comes first: an hour before it.
    private var firstHour: Int {
        let calendar = Calendar.current
        if let draft = model.draft, model.draftSurface == surface,
           days.contains(where: { calendar.isDate($0, inSameDayAs: draft.start) }) {
            return max(calendar.component(.hour, from: draft.start) - 1, 0)
        }
        if days.contains(where: { calendar.isDateInToday($0) }) {
            return max(calendar.component(.hour, from: Date()) - 1, 0)
        }
        let starts = days.compactMap { day in
            items(on: day).first(where: { !$0.isAllDay }).map { max($0.interval.start, day) }
        }
        if let first = starts.map({ calendar.component(.hour, from: $0) }).min() {
            return max(first - 1, 0)
        }
        return 8
    }

    private func rect(for interval: Interval, day: Date, index: Int, column: Int = 0, columns: Int = 1,
                      width: CGFloat) -> CGRect {
        metrics.rect(for: interval, dayStart: day, column: column, columns: columns, width: width)
            .offsetBy(dx: CGFloat(index) * width, dy: 0)
    }

    // MARK: Moving

    private func key(for item: DayItem) -> String? {
        item.move.map { "\($0.eventID)|\($0.occurrenceStart.timeIntervalSinceReferenceDate)" }
    }

    /// True while this plan is being dragged, asked about, or counting down.
    private func isBeingMoved(_ item: DayItem) -> Bool {
        if let drag, drag.isMoved, drag.key == key(for: item) { return true }
        if let preview = model.movePreview, preview.info == item.move { return true }
        if let editing = model.draftEditing, model.draftSurface == surface, editing == item.move { return true }
        return false
    }

    @ViewBuilder
    private func eventView(_ entry: GridEntry, day: Date, index: Int, width: CGFloat) -> some View {
        let item = entry.item
        let box = rect(for: item.interval, day: day, index: index, column: entry.column, columns: entry.columns,
                       width: width)
        let selection = selectionKey(for: item)
        EventBox(item: item, height: box.height, appearance: isBeingMoved(item) ? .ghost : .normal,
                 isSelected: selectedKey == selection)
            .frame(width: box.width, height: box.height)
            .offset(x: box.minX, y: box.minY)
    }

    /// The plan following the pointer, or waiting at its new place.
    @ViewBuilder
    private func moveOverlay(day: Date, index: Int, width: CGFloat) -> some View {
        let dayItems = items(on: day)
        if let drag, drag.isMoved,
           let item = dayItems.first(where: { key(for: $0) == drag.key }),
           let info = item.move,
           days.indices.contains(index + drag.days) {
            let interval = moved(info, byDays: drag.days, minutes: drag.minutes)
            let box = rect(for: interval, day: days[index + drag.days], index: index + drag.days, width: width)
            EventBox(item: item, height: box.height, appearance: .lifted)
                .frame(width: box.width, height: box.height)
                .offset(x: box.minX, y: box.minY)
                .allowsHitTesting(false)
            TimeBubble(text: Self.range(interval))
                .offset(x: max(box.maxX - 96, box.minX), y: max(box.minY - 20, 0))
                .allowsHitTesting(false)
        } else if let preview = model.movePreview, let newStart = preview.newStart,
                  let item = dayItems.first(where: { $0.move == preview.info }),
                  let target = days.firstIndex(where: { Calendar.current.isDate($0, inSameDayAs: newStart) }) {
            let minutes = Int(newStart.timeIntervalSince(preview.info.occurrenceStart) / 60)
            let box = rect(for: moved(preview.info, byMinutes: minutes), day: days[target], index: target, width: width)
            EventBox(item: item, height: box.height, appearance: .moving)
                .frame(width: box.width, height: box.height)
                .offset(x: box.minX, y: box.minY)
                .allowsHitTesting(false)
        }
    }

    /// The drag of this reminder right now, if it is being dragged (6L, 6M.1).
    private func reminderDrag(_ reminder: ReminderItem) -> DragState? {
        guard let drag, drag.key == MacReminderLook.dragPrefix + reminder.id, drag.isMoved else { return nil }
        return drag
    }

    private func moved(_ info: MoveInfo, byMinutes minutes: Int) -> Interval {
        let start = info.occurrenceStart.addingTimeInterval(Double(minutes) * 60)
        return Interval(start: start, end: start.addingTimeInterval(info.occurrenceEnd.timeIntervalSince(info.occurrenceStart)))
    }

    /// Build 6M.1: the same time `days` days later, then `minutes` on.
    private func shifted(_ date: Date, days: Int) -> Date {
        days == 0 ? date : Calendar.current.date(byAdding: .day, value: days, to: date) ?? date
    }

    private func moved(_ info: MoveInfo, byDays days: Int, minutes: Int) -> Interval {
        let start = shifted(info.occurrenceStart, days: days).addingTimeInterval(Double(minutes) * 60)
        return Interval(start: start, end: start.addingTimeInterval(info.occurrenceEnd.timeIntervalSince(info.occurrenceStart)))
    }

    /// Build 6M.1: how many days the pointer is from where the drag began,
    /// kept inside the days on screen. The menu bar shows one day: always 0.
    private func dayShift(from day: Date, to location: CGPoint) -> Int {
        guard days.count > 1, let from = days.firstIndex(of: day) else { return 0 }
        return slot(at: location).day - from
    }

    /// Every left click on the grid. An event is selected the moment the
    /// button goes down, like in Calendar; a plan dragged by more than 4 points
    /// moves (to another day on screen too, since 6M.1); a double click edits a plan
    /// or starts a new one on an empty spot.
    private func pressGesture(regions: [GridRegion], reminders: [ReminderRegion],
                              more: [MoreRegion]) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                if pointer.press == nil {
                    let hit = target(at: value.startLocation, in: regions, reminders: reminders, more: more)
                    // Build 6D.2: with a list unfolded, a click elsewhere only
                    // folds it, as a click outside a popover closes it.
                    if fold != nil {
                        pointer.press = GridPress(target: hit, consumed: true)
                        closeFold()
                        return
                    }
                    pointer.press = GridPress(target: hit)
                    if case .event(let region) = hit {
                        if selectedKey != region.key {
                            withAnimation(.easeOut(duration: 0.1)) { selectedKey = region.key }
                        }
                    } else if selectedKey != nil {
                        withAnimation(.easeOut(duration: 0.15)) { selectedKey = nil }
                    }
                }
                // Build 6L: a reminder is dragged the same way, inside its day.
                if pointer.press?.consumed != true, case .reminder(let region, _)? = pointer.press?.target {
                    if pointer.press?.dragging != true {
                        guard hypot(value.translation.width, value.translation.height) >= 4 else { return }
                        pointer.press?.dragging = true
                        model.closeDetails(in: surface)
                    }
                    let shift = dayShift(from: region.day, to: value.location)
                    let state = DragState(key: MacReminderLook.dragPrefix + region.reminder.id,
                                          minutes: reminderMinutes(value.translation.height, region, days: shift),
                                          days: shift)
                    if state != drag { drag = state }
                    return
                }
                guard pointer.press?.consumed != true, case .event(let region)? = pointer.press?.target,
                      let info = region.item.move, let key = key(for: region.item) else { return }
                if pointer.press?.dragging != true {
                    guard hypot(value.translation.width, value.translation.height) >= 4 else { return }
                    pointer.press?.dragging = true
                    model.closeDetails(in: surface)
                }
                let shift = dayShift(from: region.day, to: value.location)
                let state = DragState(key: key,
                                      minutes: snappedMinutes(value.translation.height, info: info, day: region.day, days: shift),
                                      days: shift)
                if state != drag { drag = state }
            }
            .onEnded { value in
                guard let press = pointer.press else { return }
                pointer.press = nil
                guard !press.consumed else { return }
                switch press.target {
                case .event(let region):
                    if press.dragging {
                        drag = nil
                        guard let info = region.item.move else { return }
                        let shift = dayShift(from: region.day, to: value.location)
                        let minutes = snappedMinutes(value.translation.height, info: info, day: region.day, days: shift)
                        guard minutes != 0 || shift != 0 else { return }
                        model.requestMove(region.item, to: shifted(info.occurrenceStart, days: shift)
                            .addingTimeInterval(Double(minutes) * 60))
                    } else if region.item.move != nil, isDoubleClick(on: region.key, at: value.location) {
                        fade { model.startEdit(region.item, in: surface) }
                    } else {
                        // One click: the details card, as on iPhone (stage 6).
                        openDetails(region)
                    }
                case .reminder(let region, let onCircle):
                    if press.dragging {
                        drag = nil
                        let shift = dayShift(from: region.day, to: value.location)
                        let minutes = reminderMinutes(value.translation.height, region, days: shift)
                        guard minutes != 0 || shift != 0 else { return }
                        model.requestReminderMove(region.reminder,
                                                  to: shifted(region.reminder.due, days: shift)
                                                      .addingTimeInterval(Double(minutes) * 60))
                        return
                    }
                    // The circle ticks it, as on iPhone; the rest of the row
                    // opens its card (build 6D.2).
                    if onCircle {
                        if model.details != nil || model.reminderCard != nil {
                            withAnimation(.easeOut(duration: 0.15)) { model.closeDetails(in: surface) }
                        }
                        withAnimation(.easeOut(duration: 0.15)) { model.tickReminder(region.reminder) }
                    } else {
                        openReminderCard(region.reminder, anchor: region.rect)
                    }
                case .more(let region):
                    openFold(region)
                case .slot(let slot):
                    if model.details != nil || model.reminderCard != nil {
                        withAnimation(.easeOut(duration: 0.15)) { model.closeDetails(in: surface) }
                    }
                    guard isDoubleClick(on: "grid", at: value.location) else { return }
                    let begin = self.start(of: slot)
                    fade { model.startDraft(at: begin, in: surface) }
                }
            }
    }

    private func dayEntries() -> [[GridEntry]] {
        days.map { day in
            metrics.share(entries: GridEntry.entries(for: items(on: day)), reminderDues: reminders(on: day).map(\.due),
                          rowHeight: MacReminderLook.rowHeight, dayStart: day).entries
        }
    }

    /// A meeting opened from its notification: no click says where it is, so
    /// the grid finds it, brings it on screen and opens its card there.
    private func showMeeting(_ proxy: ScrollViewProxy) async {
        guard surface == .window, let item = model.meetingToShow else { return }
        // A grid just made has no width and has not scrolled to its hour yet.
        for _ in 0..<40 where !positioned || gridWidth == 0 {
            try? await Task.sleep(nanoseconds: 25_000_000)
        }
        // Not here: the grid sliding away while another day comes in.
        guard !Task.isCancelled,
              let region = regions(dayEntries(), columnWidth: dayWidth(total: gridWidth)).first(where: { $0.item == item })
        else { return }
        if region.rect.minY < pointer.visibleTop || region.rect.maxY > pointer.visibleTop + pointer.visibleHeight {
            let hour = Calendar.current.component(.hour, from: item.interval.start)
            proxy.scrollTo(max(hour - 1, 0), anchor: .top)
            // The card is placed by what is on screen after the scroll.
            try? await Task.sleep(nanoseconds: 60_000_000)
            guard !Task.isCancelled else { return }
        }
        selectedKey = region.key
        openDetails(region)
        model.meetingShown()
    }

    /// The events' frames, in the order they are drawn.
    private func regions(_ entries: [[GridEntry]], columnWidth: CGFloat) -> [GridRegion] {
        days.enumerated().flatMap { index, day in
            (index < entries.count ? entries[index] : []).map { entry in
                GridRegion(key: selectionKey(for: entry.item), item: entry.item, day: day,
                           rect: rect(for: entry.item.interval, day: day, index: index, column: entry.column,
                                      columns: entry.columns, width: columnWidth))
            }
        }
    }

    /// The reminders' frames. They are drawn over the events, so they are
    /// found first.
    private func reminderRegions(_ entries: [[GridEntry]], columnWidth: CGFloat) -> [ReminderRegion] {
        days.enumerated().flatMap { index, day in
            MacReminderLook.layout(reminders(on: day), dayStart: day, dayIndex: index, dayWidth: columnWidth,
                                   metrics: metrics, events: index < entries.count ? entries[index] : []).rows.map { row in
                ReminderRegion(reminder: row.reminder, day: day, rect: row.rect)
            }
        }
    }

    /// The "+N" of each group that did not fit (build 6D.2).
    private func moreRegions(_ entries: [[GridEntry]], columnWidth: CGFloat) -> [MoreRegion] {
        days.enumerated().flatMap { index, day in
            MacReminderLook.layout(reminders(on: day), dayStart: day, dayIndex: index, dayWidth: columnWidth,
                                   metrics: metrics, events: index < entries.count ? entries[index] : [])
                .more.map { MoreRegion(more: $0, day: day) }
        }
    }

    /// The topmost reminder or event under a point, or the quarter hour there.
    private func target(at location: CGPoint, in regions: [GridRegion], reminders: [ReminderRegion] = [],
                        more: [MoreRegion] = []) -> GridTarget {
        if let region = reminders.last(where: { $0.rect.contains(location) }) {
            return .reminder(region, onCircle: location.x < region.rect.minX + MacReminderLook.tickZone)
        }
        if let region = more.last(where: { $0.more.rect.contains(location) }) { return .more(region) }
        if let region = regions.last(where: { $0.rect.contains(location) }) { return .event(region) }
        return .slot(slot(at: location))
    }

    /// A reminder's drag in steps of 15 minutes, inside the day it lands on,
    /// at the latest 23:45 (6L; other days since 6M.1).
    private func reminderMinutes(_ distance: CGFloat, _ region: ReminderRegion, days: Int = 0) -> Int {
        let due = shifted(region.reminder.due, days: days)
        return metrics.clamp(minutes: metrics.snappedMinutes(forDistance: distance),
                             start: due, end: due.addingTimeInterval(15 * 60), dayStart: shifted(region.day, days: days))
    }

    /// Steps of 15 minutes, kept inside the day it lands on.
    private func snappedMinutes(_ distance: CGFloat, info: MoveInfo, day: Date, days: Int = 0) -> Int {
        metrics.clamp(minutes: metrics.snappedMinutes(forDistance: distance),
                      start: shifted(info.occurrenceStart, days: days), end: shifted(info.occurrenceEnd, days: days),
                      dayStart: shifted(day, days: days))
    }

    /// Our own double-click check. SwiftUI's double-tap gesture stopped firing
    /// next to the instant press handler, so clicks are timed here instead,
    /// with the system's double-click speed.
    private func isDoubleClick(on target: String, at location: CGPoint) -> Bool {
        let now = Date()
        if let last = pointer.lastClick, last.target == target,
           now.timeIntervalSince(last.time) <= NSEvent.doubleClickInterval,
           abs(last.location.x - location.x) < 6, abs(last.location.y - location.y) < 6 {
            // A third quick click starts counting again instead of firing twice.
            pointer.lastClick = nil
            return true
        }
        pointer.lastClick = GridClick(target: target, time: now, location: location)
        return false
    }

    /// The editor appears and goes away with a short fade, like macOS popovers.
    private func fade(_ change: () -> Void) {
        withAnimation(.easeOut(duration: 0.18), change)
    }

    /// Build 6D.2: the list of a group grows down from its "+N". Any open
    /// card closes.
    private func openFold(_ region: MoreRegion) {
        guard let first = region.more.reminders.first else { return }
        if model.details != nil || model.reminderCard != nil {
            withAnimation(.easeOut(duration: 0.15)) { model.closeDetails(in: surface) }
        }
        fold = MacFold(day: region.day, ids: region.more.reminders.map(\.id), due: first.due,
                       anchor: region.more.groupRect)
    }

    private func closeFold() {
        guard fold != nil else { return }
        withAnimation(.easeOut(duration: 0.15)) {
            fold = nil
            model.closeDetails(in: surface)
        }
    }

    /// A reminder's card next to its row, in the grid or in the list.
    private func openReminderCard(_ reminder: ReminderItem, anchor: CGRect) {
        reminderAnchor = anchor
        withAnimation(.easeOut(duration: 0.15)) { model.showReminderCard(reminder, in: surface) }
    }

    /// The grid right of the hour labels and the hours on screen, for
    /// placing the list and the cards.
    private func visibleBounds(total: CGFloat) -> CGRect {
        let top = max(pointer.visibleTop, 0)
        let bottom = min(metrics.dayHeight, pointer.visibleTop + pointer.visibleHeight)
        let left = labelWidth + gap
        return CGRect(x: left, y: top, width: max(total - left, ReminderCard.width), height: max(bottom - top, 0))
    }

    /// The details card next to a plan or meeting, from a click or the menu.
    private func openDetails(_ region: GridRegion) {
        detailsAnchor = region.rect
        withAnimation(.easeOut(duration: 0.15)) { model.showDetails(region.item, in: surface) }
    }

    private func selectionKey(for item: DayItem) -> String {
        "\(item.title)|\(item.interval.start.timeIntervalSinceReferenceDate)"
    }

    /// A right-click selects the event under the pointer before its menu
    /// opens, so it is clear which event the menu belongs to.
    private func startRightClickMonitor() {
        guard rightClickMonitor == nil else { return }
        rightClickMonitor = NSEvent.addLocalMonitorForEvents(matching: .rightMouseDown) { event in
            MainActor.assumeIsolated {
                if case .event(let region)? = pointer.target { selectedKey = region.key } else { selectedKey = nil }
            }
            return event
        }
    }

    private func stopRightClickMonitor() {
        if let rightClickMonitor { NSEvent.removeMonitor(rightClickMonitor) }
        rightClickMonitor = nil
    }

    private func slot(at location: CGPoint) -> GridSlot {
        var day = 0
        if days.count > 1, gridWidth > 0 {
            let index = Int((location.x - labelWidth - gap) / dayWidth(total: gridWidth))
            day = min(max(index, 0), days.count - 1)
        }
        return GridSlot(day: day, minutes: metrics.minutes(atY: location.y))
    }

    /// The day of a slot, or the first day shown when the pointer is unknown.
    private func day(of slot: GridSlot?) -> Date {
        guard let slot, days.indices.contains(slot.day) else { return days.first ?? model.selectedDay }
        return days[slot.day]
    }

    /// The start of a slot, rounded down to a quarter hour.
    private func start(of slot: GridSlot?) -> Date {
        day(of: slot).addingTimeInterval(Double(slot?.minutes ?? metrics.minutes(atY: nil)) * 60)
    }

    static func range(_ interval: Interval) -> String {
        ClockText.range(interval.start, interval.end)
    }
}

/// A thin grab area on the top or bottom edge of a new plan. The pointer
/// turns into the up-down arrow, as on any resizable edge in macOS.
private struct ResizeHandle: View {
    @State private var hovering = false

    var body: some View {
        ZStack {
            Color.clear
            Capsule()
                .fill(Color.primary.opacity(hovering ? 0.55 : 0.25))
                .frame(width: 18, height: 2.5)
        }
        .frame(height: 7)
        .contentShape(Rectangle())
        .onHover { inside in
            hovering = inside
            if inside { NSCursor.resizeUpDown.push() } else { NSCursor.pop() }
        }
    }
}

/// A day column and a time rounded down to a quarter hour.
struct GridSlot: Equatable {
    var day: Int
    var minutes: Int

    /// Build 6R: "some empty spot" in `GridPointer.target`; the spot itself
    /// is in `GridPointer.slot`.
    static let anywhere = GridSlot(day: -1, minutes: -1)
}

/// An event's frame in the grid, for working out what was clicked.
struct GridRegion: Equatable {
    let key: String
    let item: DayItem
    let day: Date
    let rect: CGRect
}

/// A reminder's frame in the grid (build 6D).
struct ReminderRegion: Equatable {
    let reminder: ReminderItem
    let day: Date
    let rect: CGRect
}

/// The "+N" of a group of reminders and its day (build 6D.2).
struct MoreRegion: Equatable {
    let more: ReminderMore
    let day: Date
}

/// What the pointer is over: a reminder (and whether its circle), the "+N"
/// of a group, an event, or an empty quarter hour.
enum GridTarget: Equatable {
    case reminder(ReminderRegion, onCircle: Bool)
    case more(MoreRegion)
    case event(GridRegion)
    case slot(GridSlot)
}

/// A click in progress: where it began, and whether it has become a drag.
/// `consumed`: the click only folded an unfolded list (build 6D.2).
struct GridPress {
    let target: GridTarget
    var dragging = false
    var consumed = false
}

struct GridClick {
    let target: String
    let time: Date
    let location: CGPoint
}

/// The pointer over the grid. `target` is read only by the right-click menu;
/// the rest only by the mouse handlers, outside any view body.
@Observable
final class GridPointer {
    var target: GridTarget?
    /// Build 6R: the empty quarter hour last under the pointer, read when a
    /// menu item is chosen, never by a view body.
    @ObservationIgnored var slot: GridSlot?
    @ObservationIgnored var press: GridPress?
    @ObservationIgnored var lastClick: GridClick?
    /// The part of the day on screen: how far it is scrolled, and how high
    /// the visible part is. Read only when a card is placed.
    @ObservationIgnored var visibleTop: CGFloat = 0
    @ObservationIgnored var visibleHeight: CGFloat = .infinity
}

/// The right-click menu, for the event under the pointer or the empty spot.
/// A view of its own, so a pointer that moves updates this menu and not the grid.
private struct GridMenu: View {
    let pointer: GridPointer
    let model: AppModel
    let surface: DraftSurface
    let openInWindow: ((Date) -> Void)?
    let day: (GridSlot?) -> Date
    let start: (GridSlot?) -> Date
    let showDetails: (GridRegion) -> Void
    let showFold: (MoreRegion) -> Void

    var body: some View {
        if case .event(let region)? = pointer.target {
            eventMenu(region)
        } else if case .more(let region)? = pointer.target {
            // Build 6D.2: the same as a click on "+N".
            Button("Show \(region.more.reminders.count) reminders") { showFold(region) }
            Divider()
            Button("Open Reminders") { model.openRemindersApp() }
        } else if case .reminder(let region, _)? = pointer.target {
            // Build 6D: a reminder's own menu.
            Button(model.tickedReminders.contains(region.reminder.id) ? "Mark as not done" : "Mark as done") {
                model.tickReminder(region.reminder)
            }
            Divider()
            Button("Open Reminders") { model.openRemindersApp() }
        } else {
            emptyMenu()
        }
    }

    /// The same items as a long press on iPhone, Show details first (mockup
    /// MacDetails2, screen 4). The menu bar adds Open in full window.
    @ViewBuilder
    private func eventMenu(_ region: GridRegion) -> some View {
        let item = region.item
        Button("Show details") { showDetails(region) }
        if item.move != nil {
            Button("Edit…") { fade { model.startEdit(item, in: surface) } }
        }
        if let openInWindow {
            Button("Open in full window") { openInWindow(region.day) }
        }
        if item.kind == .work, item.ref != nil {
            // Holds never changes work meetings; Apple Calendar does.
            Divider()
            Button("Edit in work calendar") { model.openInCalendar(item) }
        }
        if let info = item.move {
            Divider()
            Button("Move 15 minutes later") { model.requestMove(item, to: info.occurrenceStart.addingTimeInterval(15 * 60)) }
            Button("Move 30 minutes later") { model.requestMove(item, to: info.occurrenceStart.addingTimeInterval(30 * 60)) }
            Button("Move 1 hour later") { model.requestMove(item, to: info.occurrenceStart.addingTimeInterval(60 * 60)) }
            Divider()
            Button(role: .destructive) { model.requestDelete(item) } label: {
                Label {
                    Text("Delete").foregroundStyle(HoldsPalette.deleteRed)
                } icon: {
                    Image(systemName: "trash").foregroundStyle(HoldsPalette.deleteRed)
                }
            }
        } else if case .personal = item.kind, !item.isAllDay {
            Divider()
            Text("Holds can't move this plan")
            Button("Open in Calendar") { model.openInCalendar(item) }
        }
    }

    /// Build 6R: "New plan", without the time, like "New Event" in
    /// Calendar. The time is the spot right-clicked, read when the item is
    /// chosen, so the menu needs no rebuild as the pointer moves.
    @ViewBuilder
    private func emptyMenu() -> some View {
        let calendars = model.creatableCalendars
        Button("New plan") { fade { model.startDraft(at: start(pointer.slot), in: surface) } }
            .disabled(calendars.isEmpty)
        if calendars.count > 1 {
            Menu("New plan in") {
                ForEach(calendars) { calendar in
                    Button(calendar.title) {
                        fade { model.startDraft(at: start(pointer.slot), calendarID: calendar.id, in: surface) }
                    }
                }
            }
        }
        Divider()
        if let openInWindow {
            Button("Open in full window") { openInWindow(day(pointer.slot)) }
        } else {
            Button("Open Calendar") { model.openCalendarApp() }
        }
    }

    private func fade(_ change: () -> Void) {
        withAnimation(.easeOut(duration: 0.18), change)
    }
}

extension DayGridBackground.Style {
    /// The Mac grid as it was drawn before build M: hour lines 0.075, labels
    /// 9.5 in the system's tertiary label colour, 6 points above their line.
    /// With several days, a lighter weekend and a 0.07 line where each day
    /// starts, the first included; one day has neither.
    static func mac(days: Int) -> Self {
        Self(lineColor: Color.primary.opacity(0.075),
             labelSize: 9.5,
             labelColor: Color(nsColor: .tertiaryLabelColor),
             labelRise: 6,
             lineBeforeFirstDay: days > 1,
             shadesWeekends: days > 1,
             dayLineColor: Color.primary.opacity(0.07))
    }
}

/// The new plan and its editor. A view of its own: dragging the plan changes
/// the draft on every quarter hour, and only this layer follows it, not the grid.
private struct DraftLayer: View {
    let model: AppModel
    let days: [Date]
    let surface: DraftSurface
    let pointer: GridPointer
    let total: CGFloat
    let columnWidth: CGFloat

    /// The new plan as it was when a drag on it began. While it is set the
    /// editor card is hidden and a small bubble shows the time, as when an
    /// event is moved: redrawing the card's text and time fields on every
    /// quarter hour cost more than everything else in the drag.
    @State private var draftOrigin: DraftPlan?
    /// The name typed so far, kept here so it survives the card being hidden.
    @State private var title = ""
    private let metrics = GridMetrics()

    private enum Edge { case top, bottom, whole }

    var body: some View {
        if let draft = model.draft, model.draftSurface == surface,
           let index = days.firstIndex(where: { Calendar.current.isDate(draft.start, inSameDayAs: $0) }) {
            let day = days[index]
            let box = metrics.rect(for: Interval(start: draft.start, end: draft.end), dayStart: day,
                                   column: 0, columns: 1, width: columnWidth)
                .offsetBy(dx: CGFloat(index) * columnWidth, dy: 0)
            DraftBlock(draft: draft, height: box.height)
                .frame(width: box.width, height: box.height)
                .transition(.opacity)
                .gesture(dragGesture(.whole))
                .overlay(alignment: .top) {
                    ResizeHandle().offset(y: -3).gesture(dragGesture(.top))
                }
                .overlay(alignment: .bottom) {
                    ResizeHandle().offset(y: 3).gesture(dragGesture(.bottom))
                }
                .offset(x: box.minX, y: box.minY)
            // The editor sits under the plan, or above it when the part on screen
            // ends too soon (stage 6: it used to check the whole day, and its
            // buttons went under the window's bottom edge). In a narrow week
            // column it is wider than the plan and kept on screen.
            let choices = draft.editing == nil ? model.creatableCalendars : []
            let cardHeight = DraftCard.height(choosesCalendar: choices.count > 1)
            let cardWidth = max(box.width, min(280, total - metrics.labelWidth - metrics.gap))
            let cardX = min(box.minX, total - cardWidth)
            let visibleTop = max(pointer.visibleTop, 0)
            let visibleBottom = min(metrics.dayHeight, pointer.visibleTop + pointer.visibleHeight)
            let cardY = CardPlacement.editorTop(plan: box, height: cardHeight,
                                                visibleTop: visibleTop, visibleBottom: visibleBottom)
            let below = cardY >= box.maxY
            if draftOrigin == nil {
                DraftCard(
                    draft: draft,
                    title: $title,
                    onSave: { title in fade { model.saveDraft(title: title) } },
                    onCancel: { fade { model.cancelDraft() } },
                    onMove: { model.moveDraft(to: $0) },
                    onEnd: { model.updateDraft(start: draft.start, end: $0) },
                    calendars: choices,
                    onCalendar: { model.setDraftCalendar($0) }
                )
                .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: below ? .top : .bottom)))
                .id(draft.editing.map { "\($0.eventID)\($0.occurrenceStart)" } ?? "new")
                .frame(width: cardWidth)
                .offset(x: cardX, y: cardY)
            } else {
                TimeBubble(text: DayTimeline.range(Interval(start: draft.start, end: draft.end)))
                    .offset(x: max(box.maxX - 96, box.minX), y: max(box.minY - 20, 0))
                    .allowsHitTesting(false)
            }
        }
        // A new plan or another edit starts with its own name.
        Color.clear
            .frame(width: 0, height: 0)
            .onChange(of: model.draftSerial, initial: true) { title = model.draft?.title ?? "" }
    }

    /// Drag the new plan by its body to move it, or by its top or bottom edge
    /// to change when it starts or ends. Steps of 15 minutes.
    private func dragGesture(_ edge: Edge) -> some Gesture {
        // Measured in window coordinates: the plan itself moves while it is
        // dragged, and measuring against its own moving frame made it jump.
        DragGesture(minimumDistance: 2, coordinateSpace: .global)
            .onChanged { value in
                if draftOrigin == nil {
                    withAnimation(.easeOut(duration: 0.12)) { draftOrigin = model.draft }
                }
                guard let origin = draftOrigin else { return }
                let minutes = metrics.snappedMinutes(forDistance: value.translation.height)
                let shift = TimeInterval(minutes * 60)
                switch edge {
                case .top: model.updateDraft(start: origin.start.addingTimeInterval(shift), end: origin.end)
                case .bottom: model.updateDraft(start: origin.start, end: origin.end.addingTimeInterval(shift))
                case .whole: model.moveDraft(to: origin.start.addingTimeInterval(shift))
                }
            }
            .onEnded { _ in withAnimation(.easeOut(duration: 0.18)) { draftOrigin = nil } }
    }

    private func fade(_ change: () -> Void) {
        withAnimation(.easeOut(duration: 0.18), change)
    }
}

/// The details card in the big window, next to its plan. A view of its own:
/// only it reads the card, so opening and closing it does not redraw the grid.
private struct DetailsLayer: View {
    let model: AppModel
    let surface: DraftSurface
    let anchor: CGRect?
    let pointer: GridPointer
    let total: CGFloat
    let onEdit: (DayItem) -> Void
    private let metrics = GridMetrics()

    var body: some View {
        if let details = model.details, model.detailsSurface == surface, let anchor {
            let top = max(pointer.visibleTop, 0)
            let bottom = min(metrics.dayHeight, pointer.visibleTop + pointer.visibleHeight)
            let left = metrics.labelWidth + metrics.gap
            let bounds = CGRect(x: left, y: top, width: max(total - left, DetailsCard.width),
                                height: max(bottom - top, 0))
            DetailsPopover(model: model, details: details, anchor: anchor, bounds: bounds,
                           below: details.item.isAllDay) {
                onEdit(details.item)
            }
        }
    }
}

/// Where each all-day chip stands, so an all-day event's card points at its
/// own chip and not the first of its day. Written when a chip is laid out,
/// read only when a card opens: nothing draws from it, so a chip moving
/// redraws nothing.
final class AllDayChipFrames {
    /// The row the chips sit in. It starts at the same x as the grid.
    static let space = "holdsAllDayRow"
    private var frames: [String: CGRect] = [:]

    func set(_ frame: CGRect, for item: DayItem, on surface: DraftSurface) {
        // Only the days on screen matter; old ones are dropped now and then.
        if frames.count > 200 { frames.removeAll() }
        frames[Self.key(item, surface)] = frame
    }

    func frame(for item: DayItem, on surface: DraftSurface) -> CGRect? {
        frames[Self.key(item, surface)]
    }

    private static func key(_ item: DayItem, _ surface: DraftSurface) -> String {
        "\(surface)|\(item.eventID ?? item.title)|\(item.interval.start.timeIntervalSinceReferenceDate)"
    }
}

extension View {
    /// Tells `frames` where this all-day chip stands in its row.
    func allDayChipFrame(_ item: DayItem, on surface: DraftSurface, in frames: AllDayChipFrames) -> some View {
        background(
            GeometryReader { geometry in
                Color.clear.onChange(of: geometry.frame(in: .named(AllDayChipFrames.space)), initial: true) { _, frame in
                    frames.set(frame, for: item, on: surface)
                }
            }
        )
    }
}
