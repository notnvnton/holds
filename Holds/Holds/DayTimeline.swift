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

    private struct DragState: Equatable {
        let key: String
        let minutes: Int
    }

    /// Grid geometry, shared with iPhone and iPad later.
    private let metrics = GridMetrics()
    private var hourHeight: CGFloat { metrics.hourHeight }
    private var labelWidth: CGFloat { metrics.labelWidth }
    private var gap: CGFloat { metrics.gap }

    private func items(on day: Date) -> [DayItem] { items[day] ?? [] }
    private var allItems: [DayItem] { days.flatMap { items(on: $0) } }

    var body: some View {
        let allDay = showsAllDay ? allItems.filter(\.isAllDay) : []

        VStack(alignment: .leading, spacing: 6) {
            if !allDay.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(Array(allDay.enumerated()), id: \.offset) { _, item in
                            AllDayChip(item: item)
                        }
                    }
                }
            }

            ScrollViewReader { proxy in
                ScrollView {
                    let columnWidth = dayWidth(total: gridWidth)
                    let hitRegions = regions(columnWidth: columnWidth)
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
                                let current = target(at: location, in: hitRegions)
                                if current != pointer.target { pointer.target = current }
                            }
                            .contextMenu {
                                GridMenu(pointer: pointer, model: model, surface: surface, openInWindow: openInWindow,
                                         day: { self.day(of: $0) }, start: { self.start(of: $0) })
                            }
                            .gesture(pressGesture(regions: hitRegions))
                        GeometryReader { geometry in
                            let width = dayWidth(total: geometry.size.width)
                            ForEach(Array(days.enumerated()), id: \.element) { index, day in
                                ForEach(KeyedEntry.keyed(DayLayout.place(items(on: day)))) { keyed in
                                    eventView(keyed.entry, day: day, index: index, width: width)
                                }
                                moveOverlay(day: day, index: index, width: width)
                                if Calendar.current.isDateInToday(day) {
                                    let x = labelWidth + gap + CGFloat(index) * width
                                    NowLine(dayStart: day, hourHeight: hourHeight, leading: 0)
                                        .frame(width: width + 4, alignment: .leading)
                                        .offset(x: x - 4)
                                }
                            }
                        }
                        .allowsHitTesting(false)
                        // Outside the events' container: moving the new plan does not
                        // lay the events out again.
                        DraftLayer(model: model, days: days, surface: surface,
                                   total: gridWidth, columnWidth: columnWidth)
                    }
                    .frame(height: metrics.dayHeight)
                }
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
                .onAppear { startRightClickMonitor() }
                .onDisappear { stopRightClickMonitor() }
                .onChange(of: days) { selectedKey = nil }
                .onChange(of: selectedKey) { _, key in
                    guard let onSelect else { return }
                    onSelect(key.flatMap { key in allItems.first { selectionKey(for: $0) == key } })
                }
            }
        }
    }

    /// Hour lines and labels, weekend shading and lines between days, drawn
    /// as one picture instead of a hundred small views. Clear rows behind it
    /// keep an id per hour for scrolling to the right one.
    private var hourGrid: some View {
        let days = self.days
        let metrics = self.metrics
        return Canvas { context, size in
            let gridX = metrics.labelWidth + metrics.gap
            for hour in 0..<24 {
                let y = CGFloat(hour) * metrics.hourHeight
                context.fill(Path(CGRect(x: gridX, y: y, width: max(size.width - gridX, 0), height: 0.5)),
                             with: .color(.primary.opacity(0.075)))
                let label = Text(String(format: "%02d:00", hour))
                    .font(.system(size: 9.5))
                    .monospacedDigit()
                    .foregroundStyle(.tertiary)
                context.draw(label, at: CGPoint(x: metrics.labelWidth, y: y - 6), anchor: .topTrailing)
            }
            // In the big window: a lighter weekend, and thin lines where days start.
            if days.count > 1 {
                let width = max((size.width - gridX) / CGFloat(days.count), 20)
                for (index, day) in days.enumerated() {
                    let x = gridX + CGFloat(index) * width
                    if Calendar.current.isDateInWeekend(day) {
                        context.fill(Path(CGRect(x: x, y: 0, width: width, height: size.height)),
                                     with: .color(.primary.opacity(0.025)))
                    }
                    context.fill(Path(CGRect(x: x, y: 0, width: 0.5, height: size.height)),
                                 with: .color(.primary.opacity(0.07)))
                }
            }
        }
        .background(alignment: .top) {
            VStack(spacing: 0) {
                ForEach(0..<24, id: \.self) { hour in
                    Color.clear.frame(height: metrics.hourHeight).id(hour)
                }
            }
        }
    }

    private func dayWidth(total: CGFloat) -> CGFloat {
        max((total - labelWidth - gap) / CGFloat(max(days.count, 1)), 20)
    }

    /// Today: an hour before now. Otherwise an hour before the earliest plan, or 08:00.
    private var firstHour: Int {
        let calendar = Calendar.current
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
        if let drag, drag.minutes != 0, drag.key == key(for: item) { return true }
        if let preview = model.movePreview, preview.info == item.move { return true }
        if let editing = model.draftEditing, model.draftSurface == surface, editing == item.move { return true }
        return false
    }

    @ViewBuilder
    private func eventView(_ entry: PlacedItem, day: Date, index: Int, width: CGFloat) -> some View {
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
        if let drag, drag.minutes != 0,
           let item = dayItems.first(where: { key(for: $0) == drag.key }),
           let info = item.move {
            let interval = moved(info, byMinutes: drag.minutes)
            let box = rect(for: interval, day: day, index: index, width: width)
            EventBox(item: item, height: box.height, appearance: .lifted)
                .frame(width: box.width, height: box.height)
                .offset(x: box.minX, y: box.minY)
                .allowsHitTesting(false)
            TimeBubble(text: Self.range(interval))
                .offset(x: max(box.maxX - 96, box.minX), y: max(box.minY - 20, 0))
                .allowsHitTesting(false)
        } else if let preview = model.movePreview, let newStart = preview.newStart,
                  let item = dayItems.first(where: { $0.move == preview.info }) {
            let minutes = Int(newStart.timeIntervalSince(preview.info.occurrenceStart) / 60)
            let box = rect(for: moved(preview.info, byMinutes: minutes), day: day, index: index, width: width)
            EventBox(item: item, height: box.height, appearance: .moving)
                .frame(width: box.width, height: box.height)
                .offset(x: box.minX, y: box.minY)
                .allowsHitTesting(false)
        }
    }

    private func moved(_ info: MoveInfo, byMinutes minutes: Int) -> Interval {
        let start = info.occurrenceStart.addingTimeInterval(Double(minutes) * 60)
        return Interval(start: start, end: start.addingTimeInterval(info.occurrenceEnd.timeIntervalSince(info.occurrenceStart)))
    }

    /// Every left click on the grid. An event is selected the moment the
    /// button goes down, like in Calendar; a plan dragged by more than 4 points
    /// moves (inside its own day, in this version); a double click edits a plan
    /// or starts a new one on an empty spot.
    private func pressGesture(regions: [GridRegion]) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                if pointer.press == nil {
                    let hit = target(at: value.startLocation, in: regions)
                    pointer.press = GridPress(target: hit)
                    if case .event(let region) = hit {
                        if selectedKey != region.key {
                            withAnimation(.easeOut(duration: 0.1)) { selectedKey = region.key }
                        }
                    } else if selectedKey != nil {
                        withAnimation(.easeOut(duration: 0.15)) { selectedKey = nil }
                    }
                }
                guard case .event(let region)? = pointer.press?.target,
                      let info = region.item.move, let key = key(for: region.item) else { return }
                if pointer.press?.dragging != true {
                    guard hypot(value.translation.width, value.translation.height) >= 4 else { return }
                    pointer.press?.dragging = true
                }
                let state = DragState(key: key, minutes: snappedMinutes(value.translation.height, info: info, day: region.day))
                if state != drag { drag = state }
            }
            .onEnded { value in
                guard let press = pointer.press else { return }
                pointer.press = nil
                switch press.target {
                case .event(let region):
                    if press.dragging {
                        drag = nil
                        guard let info = region.item.move else { return }
                        let minutes = snappedMinutes(value.translation.height, info: info, day: region.day)
                        guard minutes != 0 else { return }
                        model.requestMove(region.item, to: info.occurrenceStart.addingTimeInterval(Double(minutes) * 60))
                    } else if region.item.move != nil, isDoubleClick(on: region.key, at: value.location) {
                        fade { model.startEdit(region.item, in: surface) }
                    }
                case .slot(let slot):
                    guard isDoubleClick(on: "grid", at: value.location) else { return }
                    let begin = self.start(of: slot)
                    fade { model.startDraft(at: begin, in: surface) }
                }
            }
    }

    /// The events' frames, in the order they are drawn.
    private func regions(columnWidth: CGFloat) -> [GridRegion] {
        days.enumerated().flatMap { index, day in
            DayLayout.place(items(on: day)).map { entry in
                GridRegion(key: selectionKey(for: entry.item), item: entry.item, day: day,
                           rect: rect(for: entry.item.interval, day: day, index: index, column: entry.column,
                                      columns: entry.columns, width: columnWidth))
            }
        }
    }

    /// The topmost event under a point, or the quarter hour there.
    private func target(at location: CGPoint, in regions: [GridRegion]) -> GridTarget {
        if let region = regions.last(where: { $0.rect.contains(location) }) { return .event(region) }
        return .slot(slot(at: location))
    }

    /// Steps of 15 minutes, kept inside the day on screen.
    private func snappedMinutes(_ distance: CGFloat, info: MoveInfo, day: Date) -> Int {
        metrics.clamp(minutes: metrics.snappedMinutes(forDistance: distance),
                      start: info.occurrenceStart, end: info.occurrenceEnd, dayStart: day)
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
private struct GridSlot: Equatable {
    var day: Int
    var minutes: Int
}

/// An event's frame in the grid, for working out what was clicked.
private struct GridRegion: Equatable {
    let key: String
    let item: DayItem
    let day: Date
    let rect: CGRect
}

/// What the pointer is over: an event, or an empty quarter hour.
private enum GridTarget: Equatable {
    case event(GridRegion)
    case slot(GridSlot)
}

/// A click in progress: where it began, and whether it has become a drag.
private struct GridPress {
    let target: GridTarget
    var dragging = false
}

private struct GridClick {
    let target: String
    let time: Date
    let location: CGPoint
}

/// The pointer over the grid. `target` is read only by the right-click menu;
/// the rest only by the mouse handlers, outside any view body.
@Observable
private final class GridPointer {
    var target: GridTarget?
    @ObservationIgnored var press: GridPress?
    @ObservationIgnored var lastClick: GridClick?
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

    var body: some View {
        if case .event(let region)? = pointer.target {
            eventMenu(region.item, day: region.day)
        } else {
            emptyMenu(pointerSlot)
        }
    }

    private var pointerSlot: GridSlot? {
        if case .slot(let slot)? = pointer.target { return slot }
        return nil
    }

    @ViewBuilder
    private func eventMenu(_ item: DayItem, day: Date) -> some View {
        if item.move != nil {
            Button("Edit…") { fade { model.startEdit(item, in: surface) } }
        }
        if let openInWindow {
            Button("Open in full window") { openInWindow(day) }
        } else if item.kind == .work {
            // Holds never changes work meetings; Apple Calendar does.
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
        }
    }

    @ViewBuilder
    private func emptyMenu(_ slot: GridSlot?) -> some View {
        let begin = self.start(slot)
        let time = ClockText.time(begin)
        let calendars = model.creatableCalendars
        Button("New plan at \(time)") { fade { model.startDraft(at: begin, in: surface) } }
            .disabled(calendars.isEmpty)
        if calendars.count > 1 {
            Menu("New plan in") {
                ForEach(calendars) { calendar in
                    Button(calendar.title) { fade { model.startDraft(at: begin, calendarID: calendar.id, in: surface) } }
                }
            }
        }
        Divider()
        if let openInWindow {
            Button("Open in full window") { openInWindow(self.day(slot)) }
        } else {
            Button("Open Calendar") { model.openCalendarApp() }
        }
    }

    private func fade(_ change: () -> Void) {
        withAnimation(.easeOut(duration: 0.18), change)
    }
}

/// An event in the grid with an id that belongs to the event, not to its
/// place in the list. With place numbers, deleting a plan handed each later
/// event the view of the one before it, and they slid up into each other.
private struct KeyedEntry: Identifiable {
    let id: String
    let entry: PlacedItem

    static func keyed(_ placed: [PlacedItem]) -> [KeyedEntry] {
        var seen: [String: Int] = [:]
        return placed.map { entry in
            let item = entry.item
            let base: String
            if let move = item.move {
                base = "\(move.eventID)|\(move.occurrenceStart.timeIntervalSinceReferenceDate)"
            } else {
                base = "\(item.eventID ?? item.title)|\(item.interval.start.timeIntervalSinceReferenceDate)"
                    + "|\(item.interval.end.timeIntervalSinceReferenceDate)"
            }
            // Two identical events still get two different ids.
            let count = seen[base, default: 0]
            seen[base] = count + 1
            return KeyedEntry(id: count == 0 ? base : "\(base)#\(count)", entry: entry)
        }
    }
}

/// The new plan and its editor. A view of its own: dragging the plan changes
/// the draft on every quarter hour, and only this layer follows it, not the grid.
private struct DraftLayer: View {
    let model: AppModel
    let days: [Date]
    let surface: DraftSurface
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
            // The editor sits under the plan, or above it near the end of the day.
            // In a narrow week column it is wider than the plan and kept on screen.
            let cardHeight: CGFloat = 104
            let cardWidth = max(box.width, min(280, total - metrics.labelWidth - metrics.gap))
            let cardX = min(box.minX, total - cardWidth)
            let below = box.maxY + 6 + cardHeight <= metrics.dayHeight
            if draftOrigin == nil {
                DraftCard(
                    draft: draft,
                    title: $title,
                    onSave: { title in fade { model.saveDraft(title: title) } },
                    onCancel: { fade { model.cancelDraft() } },
                    onMove: { model.moveDraft(to: $0) },
                    onEnd: { model.updateDraft(start: draft.start, end: $0) }
                )
                .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: below ? .top : .bottom)))
                .id(draft.editing.map { "\($0.eventID)\($0.occurrenceStart)" } ?? "new")
                .frame(width: cardWidth)
                .offset(x: cardX, y: below ? box.maxY + 6 : box.minY - 6 - cardHeight)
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
