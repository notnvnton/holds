import AppKit
import SwiftUI
import SyncCore

/// A one-day grid like a calendar's day view. Each personal plan appears once,
/// with its block shown as a status rather than as a second event.
struct DayTimeline: View {
    let model: AppModel
    @Environment(\.colorScheme) private var scheme
    @State private var drag: DragState?
    /// Where the pointer was last seen over the grid, for "New plan at …".
    @State private var hoverY: CGFloat?
    /// The new plan as it was when a drag on it began.
    @State private var draftOrigin: DraftPlan?
    /// The event last clicked or right-clicked, drawn a little darker.
    @State private var selectedKey: String?
    @State private var hoveredKey: String?
    @State private var rightClickMonitor: Any?
    @State private var lastClick: LastClick?

    private struct LastClick {
        let target: String
        let time: Date
        let location: CGPoint
    }
    /// Hidden for a moment on open until scrolled to the right hour, so the
    /// grid never visibly travels down from midnight.
    @State private var positioned = false

    private enum DraftEdge { case top, bottom, whole }

    private struct DragState: Equatable {
        let key: String
        let minutes: Int
    }

    private let hourHeight: CGFloat = 36
    private let labelWidth: CGFloat = 38
    private let gap: CGFloat = 4

    var body: some View {
        let allDay = model.dayItems.filter(\.isAllDay)
        let placed = DayLayout.place(model.dayItems)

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
                    ZStack(alignment: .topLeading) {
                        hourGrid
                            .contentShape(Rectangle())
                            .onContinuousHover { phase in
                                if case .active(let location) = phase { hoverY = location.y }
                            }
                            .contextMenu { emptySlotMenu }
                            // Cleared the moment the button goes down, with a short fade,
                            // instead of after the wait for a possible double click.
                            // One press handler for both: the selection clears the moment
                            // the button goes down, and a second click soon after on the
                            // same spot starts a new plan there.
                            .simultaneousGesture(
                                DragGesture(minimumDistance: 0)
                                    .onChanged { _ in
                                        if selectedKey != nil {
                                            withAnimation(.easeOut(duration: 0.15)) { selectedKey = nil }
                                        }
                                    }
                                    .onEnded { value in
                                        guard isDoubleClick(on: "grid", at: value.location) else { return }
                                        hoverY = value.location.y
                                        model.startDraft(at: hoveredStart)
                                    }
                            )
                        GeometryReader { geometry in
                            let width = geometry.size.width - labelWidth - gap
                            ForEach(placed) { entry in
                                eventView(entry, width: width)
                            }
                            moveOverlay(width: width)
                            if let draft = model.draft,
                               Calendar.current.isDate(draft.start, inSameDayAs: model.selectedDay) {
                                let box = rect(for: Interval(start: draft.start, end: draft.end), width: width)
                                DraftBlock(draft: draft, height: box.height)
                                    .frame(width: box.width, height: box.height)
                                    .gesture(draftGesture(.whole))
                                    .overlay(alignment: .top) {
                                        ResizeHandle().offset(y: -3).gesture(draftGesture(.top))
                                    }
                                    .overlay(alignment: .bottom) {
                                        ResizeHandle().offset(y: 3).gesture(draftGesture(.bottom))
                                    }
                                    .offset(x: box.minX, y: box.minY)
                                // The editor sits under the plan, or above it near the end of the day.
                                let cardHeight: CGFloat = 104
                                let below = box.maxY + 6 + cardHeight <= hourHeight * 24
                                DraftCard(
                                    draft: draft,
                                    onSave: { model.saveDraft(title: $0) },
                                    onCancel: { model.cancelDraft() },
                                    onMove: { model.moveDraft(to: $0) },
                                    onEnd: { model.updateDraft(start: draft.start, end: $0) }
                                )
                                .id(draft.editing.map { "\($0.eventID)\($0.occurrenceStart)" } ?? "new")
                                .frame(width: box.width)
                                .offset(x: box.minX, y: below ? box.maxY + 6 : box.minY - 6 - cardHeight)
                            }
                            if model.isShowingToday {
                                NowLine(dayStart: model.selectedDay, hourHeight: hourHeight, leading: labelWidth + gap - 4)
                            }
                        }
                    }
                    .frame(height: hourHeight * 24)
                }
                .frame(height: 340)
                // Opens already scrolled to the right hour, instead of
                // visibly scrolling down from midnight after it appears.
                .defaultScrollAnchor(initialAnchor)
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
                    // Let the day's plans load, then jump without animation.
                    try? await Task.sleep(nanoseconds: 30_000_000)
                    var instant = Transaction()
                    instant.disablesAnimations = true
                    withTransaction(instant) { proxy.scrollTo(firstHour, anchor: .top) }
                    positioned = true
                }
                .onAppear { startRightClickMonitor() }
                .onDisappear { stopRightClickMonitor() }
                .onChange(of: model.selectedDay) { selectedKey = nil }
            }
        }
    }

    private var hourGrid: some View {
        VStack(spacing: 0) {
            ForEach(0..<24, id: \.self) { hour in
                HStack(alignment: .top, spacing: gap) {
                    Text(String(format: "%02d:00", hour))
                        .font(.system(size: 9.5))
                        .monospacedDigit()
                        .foregroundStyle(.tertiary)
                        .frame(width: labelWidth, alignment: .trailing)
                        .offset(y: -6)
                    VStack(spacing: 0) {
                        Rectangle().fill(Color.primary.opacity(0.075)).frame(height: 0.5)
                        Spacer(minLength: 0)
                    }
                }
                .frame(height: hourHeight)
                .id(hour)
            }
        }
    }

    /// Today: an hour before now. Another day: an hour before the first plan, or 08:00.
    /// The scroll position that puts `firstHour` at the top of the grid.
    private var initialAnchor: UnitPoint {
        let scrollable = hourHeight * 24 - 340
        guard scrollable > 0 else { return .top }
        let y = min(max(CGFloat(firstHour) * hourHeight / scrollable, 0), 1)
        return UnitPoint(x: 0, y: y)
    }

    private var firstHour: Int {
        let calendar = Calendar.current
        if model.isShowingToday {
            return max(calendar.component(.hour, from: Date()) - 1, 0)
        }
        if let first = model.dayItems.first(where: { !$0.isAllDay }) {
            let start = max(first.interval.start, model.selectedDay)
            return max(calendar.component(.hour, from: start) - 1, 0)
        }
        return 8
    }

    private func rect(for interval: Interval, column: Int = 0, columns: Int = 1, width: CGFloat) -> CGRect {
        let dayStart = model.selectedDay
        let dayLength: TimeInterval = 24 * 3600
        let start = max(interval.start.timeIntervalSince(dayStart), 0)
        let end = min(interval.end.timeIntervalSince(dayStart), dayLength)
        let y = CGFloat(start / 3600) * hourHeight
        let height = max(CGFloat((end - start) / 3600) * hourHeight - 2, 16)
        let columnWidth = width / CGFloat(columns)
        let x = labelWidth + gap + columnWidth * CGFloat(column)
        return CGRect(x: x, y: y + 1, width: max(columnWidth - 2, 10), height: height)
    }

    // MARK: Moving

    private func key(for item: DayItem) -> String? {
        item.move.map { "\($0.eventID)|\($0.occurrenceStart.timeIntervalSinceReferenceDate)" }
    }

    /// True while this plan is being dragged, asked about, or counting down.
    private func isBeingMoved(_ item: DayItem) -> Bool {
        if let drag, drag.minutes != 0, drag.key == key(for: item) { return true }
        if let preview = model.movePreview, preview.info == item.move { return true }
        if let editing = model.draft?.editing, editing == item.move { return true }
        return false
    }

    @ViewBuilder
    private func eventView(_ entry: PlacedItem, width: CGFloat) -> some View {
        let item = entry.item
        let box = rect(for: item.interval, column: entry.column, columns: entry.columns, width: width)
        let selection = selectionKey(for: item)
        EventBox(item: item, height: box.height, appearance: isBeingMoved(item) ? .ghost : .normal,
                 isSelected: selectedKey == selection)
            .frame(width: box.width, height: box.height)
            .onHover { inside in
                if inside { hoveredKey = selection } else if hoveredKey == selection { hoveredKey = nil }
            }
            .offset(x: box.minX, y: box.minY)
            .gesture(dragGesture(for: item), including: item.move == nil ? .subviews : .all)
            // Selected the moment the button goes down, like in Calendar, rather
            // than after the system waits to see whether it is a double click.
            .simultaneousGesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .global)
                    .onChanged { _ in
                        if selectedKey != selection {
                            withAnimation(.easeOut(duration: 0.1)) { selectedKey = selection }
                        }
                    }
                    .onEnded { value in
                        guard item.move != nil, isDoubleClick(on: selection, at: value.location) else { return }
                        model.startEdit(item)
                    }
            )
            .contextMenu { contextMenu(for: item) }
    }

    /// The plan following the pointer, or waiting at its new place.
    @ViewBuilder
    private func moveOverlay(width: CGFloat) -> some View {
        if let drag, drag.minutes != 0,
           let item = model.dayItems.first(where: { key(for: $0) == drag.key }),
           let info = item.move {
            let interval = moved(info, byMinutes: drag.minutes)
            let box = rect(for: interval, width: width)
            EventBox(item: item, height: box.height, appearance: .lifted)
                .frame(width: box.width, height: box.height)
                .offset(x: box.minX, y: box.minY)
                .allowsHitTesting(false)
            TimeBubble(text: Self.range(interval))
                .offset(x: box.maxX - 96, y: max(box.minY - 20, 0))
                .allowsHitTesting(false)
        } else if let preview = model.movePreview, let newStart = preview.newStart,
                  let item = model.dayItems.first(where: { $0.move == preview.info }) {
            let minutes = Int(newStart.timeIntervalSince(preview.info.occurrenceStart) / 60)
            let box = rect(for: moved(preview.info, byMinutes: minutes), width: width)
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

    private func dragGesture(for item: DayItem) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .global)
            .onChanged { value in
                guard let info = item.move, let key = key(for: item) else { return }
                let state = DragState(key: key, minutes: snappedMinutes(value.translation.height, info: info))
                if state != drag { drag = state }
            }
            .onEnded { value in
                defer { drag = nil }
                guard let info = item.move else { return }
                let minutes = snappedMinutes(value.translation.height, info: info)
                guard minutes != 0 else { return }
                model.requestMove(item, to: info.occurrenceStart.addingTimeInterval(Double(minutes) * 60))
            }
    }

    /// Steps of 15 minutes, kept inside the day on screen.
    private func snappedMinutes(_ distance: CGFloat, info: MoveInfo) -> Int {
        let raw = Double(distance / hourHeight) * 60
        let snapped = Int((raw / 15).rounded()) * 15
        let dayStart = model.selectedDay
        let duration = info.occurrenceEnd.timeIntervalSince(info.occurrenceStart)
        let earliest = Int((dayStart.timeIntervalSince(info.occurrenceStart) / 60).rounded(.up))
        let latest = Int((dayStart.addingTimeInterval(24 * 3600 - duration).timeIntervalSince(info.occurrenceStart) / 60).rounded(.down))
        return min(max(snapped, earliest), latest)
    }

    @ViewBuilder
    private func contextMenu(for item: DayItem) -> some View {
        if item.move != nil {
            Button("Edit…") { model.startEdit(item) }
        }
        Button("Open in Calendar") { model.openInCalendar(item) }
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

    /// Drag the new plan by its body to move it, or by its top or bottom edge
    /// to change when it starts or ends. Steps of 15 minutes.
    private func draftGesture(_ edge: DraftEdge) -> some Gesture {
        // Measured in window coordinates: the plan itself moves while it is
        // dragged, and measuring against its own moving frame made it jump.
        DragGesture(minimumDistance: 2, coordinateSpace: .global)
            .onChanged { value in
                if draftOrigin == nil { draftOrigin = model.draft }
                guard let origin = draftOrigin else { return }
                let minutes = Int((Double(value.translation.height / hourHeight) * 60 / 15).rounded()) * 15
                let shift = TimeInterval(minutes * 60)
                switch edge {
                case .top: model.updateDraft(start: origin.start.addingTimeInterval(shift), end: origin.end)
                case .bottom: model.updateDraft(start: origin.start, end: origin.end.addingTimeInterval(shift))
                case .whole: model.moveDraft(to: origin.start.addingTimeInterval(shift))
                }
            }
            .onEnded { _ in draftOrigin = nil }
    }

    /// Our own double-click check. SwiftUI's double-tap gesture stopped firing
    /// next to the instant press handler, so clicks are timed here instead,
    /// with the system's double-click speed.
    private func isDoubleClick(on target: String, at location: CGPoint) -> Bool {
        let now = Date()
        if let last = lastClick, last.target == target,
           now.timeIntervalSince(last.time) <= NSEvent.doubleClickInterval,
           abs(last.location.x - location.x) < 6, abs(last.location.y - location.y) < 6 {
            // A third quick click starts counting again instead of firing twice.
            lastClick = nil
            return true
        }
        lastClick = LastClick(target: target, time: now, location: location)
        return false
    }

    private func selectionKey(for item: DayItem) -> String {
        "\(item.title)|\(item.interval.start.timeIntervalSinceReferenceDate)"
    }

    /// A right-click selects the event under the pointer before its menu
    /// opens, so it is clear which event the menu belongs to.
    private func startRightClickMonitor() {
        guard rightClickMonitor == nil else { return }
        rightClickMonitor = NSEvent.addLocalMonitorForEvents(matching: .rightMouseDown) { event in
            MainActor.assumeIsolated { selectedKey = hoveredKey }
            return event
        }
    }

    private func stopRightClickMonitor() {
        if let rightClickMonitor { NSEvent.removeMonitor(rightClickMonitor) }
        rightClickMonitor = nil
    }

    /// The time under the pointer, rounded down to a quarter hour.
    private var hoveredStart: Date {
        let minutes = Int(((hoverY ?? hourHeight * 9) / hourHeight) * 60)
        let snapped = min(max(minutes / 15 * 15, 0), 23 * 60)
        return model.selectedDay.addingTimeInterval(Double(snapped) * 60)
    }

    @ViewBuilder
    private var emptySlotMenu: some View {
        let start = hoveredStart
        let time = start.formatted(date: .omitted, time: .shortened)
        let calendars = model.creatableCalendars
        Button("New plan at \(time)") { model.startDraft(at: start) }
            .disabled(calendars.isEmpty)
        if calendars.count > 1 {
            Menu("New plan in") {
                ForEach(calendars) { calendar in
                    Button(calendar.title) { model.startDraft(at: start, calendarID: calendar.id) }
                }
            }
        }
        Divider()
        Button("Open Calendar") { model.openCalendarApp() }
    }

    static func range(_ interval: Interval) -> String {
        let start = interval.start.formatted(date: .omitted, time: .shortened)
        let end = interval.end.formatted(date: .omitted, time: .shortened)
        return "\(start) to \(end)"
    }
}

private struct NowLine: View {
    let dayStart: Date
    let hourHeight: CGFloat
    let leading: CGFloat

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let y = CGFloat(context.date.timeIntervalSince(dayStart) / 3600) * hourHeight
            ZStack(alignment: .leading) {
                Rectangle().fill(HoldsPalette.nowRed).frame(height: 1)
                Circle().fill(HoldsPalette.nowRed).frame(width: 7, height: 7).offset(x: -3)
            }
            .padding(.leading, leading)
            .offset(y: y - 1)
        }
    }
}

/// Matte macOS-style colors, tuned separately for dark and light appearance.
enum HoldsPalette {
    struct Tint {
        let top: Color
        let bottom: Color
        let bar: Color
        let title: Color
        let detail: Color
    }

    static func hold(_ scheme: ColorScheme) -> Tint {
        scheme == .dark
            ? Tint(top: rgb(118, 176, 163, 0.40), bottom: rgb(96, 152, 141, 0.24), bar: rgb(125, 189, 175),
                   title: rgb(214, 237, 232), detail: rgb(214, 237, 232, 0.72))
            : Tint(top: rgb(104, 160, 148, 0.30), bottom: rgb(104, 160, 148, 0.17), bar: rgb(94, 156, 145),
                   title: rgb(39, 84, 76), detail: rgb(39, 84, 76, 0.72))
    }

    static func work(_ scheme: ColorScheme) -> Tint {
        scheme == .dark
            ? Tint(top: rgb(132, 150, 204, 0.38), bottom: rgb(112, 130, 186, 0.22), bar: rgb(140, 159, 214),
                   title: rgb(220, 226, 245), detail: rgb(220, 226, 245, 0.72))
            : Tint(top: rgb(120, 138, 194, 0.28), bottom: rgb(120, 138, 194, 0.15), bar: rgb(115, 136, 196),
                   title: rgb(47, 63, 110), detail: rgb(47, 63, 110, 0.72))
    }

    static func muted(_ scheme: ColorScheme) -> Tint {
        scheme == .dark
            ? Tint(top: rgb(150, 150, 158, 0.26), bottom: rgb(150, 150, 158, 0.14), bar: rgb(150, 150, 158),
                   title: rgb(225, 225, 230), detail: rgb(225, 225, 230, 0.66))
            : Tint(top: rgb(120, 120, 128, 0.20), bottom: rgb(120, 120, 128, 0.10), bar: rgb(130, 130, 138),
                   title: rgb(60, 60, 67), detail: rgb(60, 60, 67, 0.66))
    }

    static let amber = rgb(217, 168, 96)
    /// A muted red for destructive actions, not the alarm red of errors.
    static let deleteRed = rgb(214, 104, 96)
    static let nowRed = rgb(229, 100, 91)

    static func rgb(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> Color {
        Color(.sRGB, red: r / 255, green: g / 255, blue: b / 255, opacity: a)
    }
}

private struct EventBox: View {
    enum Appearance { case normal, ghost, lifted, moving }

    let item: DayItem
    let height: CGFloat
    var appearance: Appearance = .normal
    var isSelected = false
    @Environment(\.colorScheme) private var scheme

    private var tint: HoldsPalette.Tint {
        switch item.kind {
        case .work: return HoldsPalette.work(scheme)
        case .personal(.notBlocked): return HoldsPalette.muted(scheme)
        case .personal: return HoldsPalette.hold(scheme)
        }
    }

    /// Drawn as a dashed outline instead of a filled card.
    private var isOutline: Bool {
        switch appearance {
        case .ghost, .moving: return true
        case .lifted: return false
        case .normal: return item.kind == .personal(.pending)
        }
    }

    private var symbol: (name: String, color: Color?)? {
        if appearance == .moving { return ("clock", HoldsPalette.amber) }
        if appearance == .ghost { return nil }
        switch item.kind {
        case .personal(.blocked): return ("lock.fill", nil)
        case .personal(.pending): return ("clock", HoldsPalette.amber)
        case .personal(.notBlocked): return ("minus.circle", nil)
        case .work: return nil
        }
    }

    private var status: String {
        switch item.kind {
        case .work: return "Work"
        case .personal(.blocked): return "Blocked at work"
        case .personal(.pending): return "Not blocked yet"
        case .personal(.notBlocked): return "Not blocked by a rule"
        }
    }

    private var timeRange: String {
        let start = item.interval.start.formatted(date: .omitted, time: .shortened)
        let end = item.interval.end.formatted(date: .omitted, time: .shortened)
        return "\(start) to \(end)"
    }

    var body: some View {
        let tint = self.tint
        let title = item.title.isEmpty ? "(No title)" : item.title
        let small = height < 30
        let detail: String? = {
            switch appearance {
            case .ghost, .lifted: return nil
            case .moving: return "Moving here"
            case .normal: return item.kind == .personal(.pending) ? status : timeRange
            }
        }()
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                if let symbol {
                    Image(systemName: symbol.name)
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(symbol.color ?? tint.title.opacity(0.85))
                }
                Text(title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .kerning(-0.1)
                    .foregroundStyle(tint.title)
                    .lineLimit(1)
            }
            if !small, let detail {
                Text(detail)
                    .font(.system(size: 10.5))
                    .foregroundStyle(tint.detail)
                    .lineLimit(1)
            }
        }
        .padding(.leading, 10)
        .padding(.trailing, 6)
        .padding(.vertical, small ? 1 : 3)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .opacity(appearance == .ghost ? 0.45 : 1)
        .background {
            if !isOutline {
                LinearGradient(colors: [tint.top, tint.bottom], startPoint: .top, endPoint: .bottom)
                if appearance == .lifted {
                    tint.top.opacity(0.6)
                }
                if isSelected {
                    // A touch deeper, like a selected event in Calendar.
                    tint.bar.opacity(scheme == .dark ? 0.28 : 0.22)
                }
            }
        }
        .overlay(alignment: .leading) {
            if !isOutline {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(tint.bar)
                    .frame(width: 3)
                    .padding(.vertical, 2.5)
                    .padding(.leading, 2.5)
            }
        }
        .overlay {
            if isOutline {
                RoundedRectangle(cornerRadius: 5)
                    .stroke(tint.bar.opacity(appearance == .ghost ? 0.4 : 0.75),
                            style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 5))
        .overlay {
            if isSelected {
                RoundedRectangle(cornerRadius: 5).stroke(tint.bar.opacity(0.9), lineWidth: 1)
            }
        }
        .shadow(color: .black.opacity(appearance == .lifted ? 0.35 : 0), radius: 8, y: 4)
    }
}

private struct AllDayChip: View {
    let item: DayItem
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let tint: HoldsPalette.Tint = item.kind == .work ? HoldsPalette.work(scheme) : HoldsPalette.hold(scheme)
        Text(item.title.isEmpty ? "(No title)" : item.title)
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(tint.title)
            .lineLimit(1)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(
                LinearGradient(colors: [tint.top, tint.bottom], startPoint: .top, endPoint: .bottom),
                in: Capsule()
            )
            .help("All day")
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
