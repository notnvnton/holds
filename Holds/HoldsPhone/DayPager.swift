import HoldsUI
import Observation
import SwiftUI
import SyncCore
import UIKit

/// What My day shows: Day, 3 Days or Month, which page, the selected event and
/// the hour at the top, shared by every page so a swipe lands on the same hour.
@Observable
final class MyDayState {
    enum Span: String, CaseIterable {
        case day
        case threeDays
        case month

        /// Days on one page of the day grid.
        var pageDays: Int { self == .threeDays ? 3 : 1 }
    }

    private(set) var span: Span
    /// The first day of the page on screen, at midnight.
    private(set) var anchor: Date
    /// Changes whenever the pager must be told to show another page.
    private(set) var jump = 0
    /// The event tapped last, by its grid id.
    var selectedKey: String?
    /// The event lifted by the long-press menu: hidden in the grid meanwhile,
    /// because the lifted copy is a picture and iOS does not hide the original.
    var liftedKey: String?

    /// A plan being dragged: drawn as an outline at its old time and as
    /// "Moving here" at the quarter hour under the finger.
    struct DragMove: Equatable {
        let key: String
        let info: MoveInfo
        let newStart: Date
    }
    var dragMove: DragMove?
    /// Month: the first of the month on screen, and the day picked in it.
    private(set) var monthStart: Date
    private(set) var monthSelected: Date
    /// Top of the visible hours, in hours after midnight. Written on every
    /// scroll, so nothing watches it.
    @ObservationIgnored var topHour: Double?

    private let defaults = UserDefaults.standard
    private static let spanKey = "myDaySpanName"

    init() {
        let today = Calendar.current.startOfDay(for: Date())
        span = Span(rawValue: UserDefaults.standard.string(forKey: Self.spanKey) ?? "") ?? .day
        anchor = today
        monthStart = Self.firstOfMonth(today)
        monthSelected = today
    }

    var days: [Date] {
        (0..<span.pageDays).compactMap { Calendar.current.date(byAdding: .day, value: $0, to: anchor) }
    }

    func setSpan(_ new: Span) {
        guard new != span else { return }
        if new == .month {
            monthStart = Self.firstOfMonth(anchor)
            monthSelected = anchor
        }
        span = new
        defaults.set(new.rawValue, forKey: Self.spanKey)
        selectedKey = nil
        jump += 1
    }

    /// Today's page, an hour before now at the top; in Month, this month with today picked.
    func goToday() {
        let today = Calendar.current.startOfDay(for: Date())
        anchor = today
        monthStart = Self.firstOfMonth(today)
        monthSelected = today
        topHour = Double(max(Calendar.current.component(.hour, from: Date()) - 1, 0))
        selectedKey = nil
        jump += 1
    }

    /// A day from the 3 Days header or from Month, as a single day.
    func openDay(_ day: Date) {
        span = .day
        defaults.set(Span.day.rawValue, forKey: Self.spanKey)
        anchor = Calendar.current.startOfDay(for: day)
        selectedKey = nil
        jump += 1
    }

    /// Month: the first tap picks a day, a second tap on it opens it as Day.
    func pickInMonth(_ day: Date) {
        let day = Calendar.current.startOfDay(for: day)
        if day == monthSelected {
            openDay(day)
        } else {
            monthSelected = day
            if !Calendar.current.isDate(day, equalTo: monthStart, toGranularity: .month) {
                monthStart = Self.firstOfMonth(day)
            }
        }
    }

    /// Month: the next or previous month, with today or the 1st picked.
    func shiftMonth(by months: Int) {
        let calendar = Calendar.current
        guard let start = calendar.date(byAdding: .month, value: months, to: monthStart) else { return }
        monthStart = start
        let today = calendar.startOfDay(for: Date())
        monthSelected = calendar.isDate(today, equalTo: start, toGranularity: .month) ? today : start
        anchor = monthSelected
    }

    /// Told by the pager after a swipe.
    func pageDidChange(to start: Date) {
        guard start != anchor else { return }
        anchor = start
        selectedKey = nil
    }

    private static func firstOfMonth(_ date: Date) -> Date {
        Calendar.current.dateInterval(of: .month, for: date)?.start ?? date
    }
}

extension GridMetrics {
    /// From the mockups: Day 46 points per hour, labels 38, grid from 46;
    /// 3 Days 40 per hour, labels 32, grid from 40.
    static let phoneDay = GridMetrics(hourHeight: 46, labelWidth: 38, gap: 8)
    static let phoneThreeDays = GridMetrics(hourHeight: 40, labelWidth: 32, gap: 8)
}

/// Days side by side as pages: a swipe turns one page, which is one day in
/// Day and three days in 3 Days. Built on UIPageViewController, so the
/// horizontal swipe and each page's vertical scroll are UIKit's own and do
/// not fight.
struct DayPager: UIViewControllerRepresentable {
    let state: MyDayState
    let store: DayStore
    /// Read by the parent and passed in, so a change reaches `update`.
    let jump: Int
    /// A tap or a menu line on an event.
    let perform: (EventAction, DayItem) -> Void
    /// A new plan at this time, from a double tap or the menu on empty time.
    let create: (Date) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(state: state, store: store, perform: perform, create: create)
    }

    func makeUIViewController(context: Context) -> UIPageViewController {
        let pager = UIPageViewController(transitionStyle: .scroll, navigationOrientation: .horizontal,
                                         options: [.interPageSpacing: 0])
        pager.dataSource = context.coordinator
        pager.delegate = context.coordinator
        pager.view.backgroundColor = .clear
        context.coordinator.pager = pager
        context.coordinator.lastJump = jump
        store.loadNow(state.days)
        pager.setViewControllers([context.coordinator.page(start: state.anchor, span: state.span)],
                                 direction: .forward, animated: false)
        return pager
    }

    func updateUIViewController(_ pager: UIPageViewController, context: Context) {
        context.coordinator.perform = perform
        context.coordinator.create = create
        context.coordinator.apply(jump: jump)
    }

    final class Coordinator: NSObject, UIPageViewControllerDataSource, UIPageViewControllerDelegate {
        let state: MyDayState
        let store: DayStore
        var perform: (EventAction, DayItem) -> Void
        var create: (Date) -> Void
        weak var pager: UIPageViewController?
        var lastJump = 0
        /// True from the start of a swipe to its end.
        private var isTurning = false
        private var jumpWaiting = false

        init(state: MyDayState, store: DayStore, perform: @escaping (EventAction, DayItem) -> Void,
             create: @escaping (Date) -> Void) {
            self.state = state
            self.store = store
            self.perform = perform
            self.create = create
            super.init()
        }

        func page(start: Date, span: MyDayState.Span) -> DayPageController {
            DayPageController(start: start, span: span, state: state, store: store,
                              perform: { [weak self] action, item in self?.perform(action, item) },
                              create: { [weak self] start in self?.create(start) })
        }

        /// Jumps happen without animation. An animated jump leaves the
        /// pager showing the wrong neighbour on the next swipe (known bug of
        /// the scroll style), and on iOS 26 one that overlaps a swipe can
        /// crash; a jump during a swipe waits for the swipe to end.
        func apply(jump: Int) {
            guard jump != lastJump else { return }
            guard !isTurning else {
                jumpWaiting = true
                return
            }
            lastJump = jump
            jumpWaiting = false
            guard let pager, state.span != .month else { return }
            store.loadNow(state.days)
            pager.setViewControllers([page(start: state.anchor, span: state.span)],
                                     direction: .forward, animated: false)
        }

        func pageViewController(_ pageViewController: UIPageViewController,
                                viewControllerBefore viewController: UIViewController) -> UIViewController? {
            guard let current = viewController as? DayPageController,
                  let start = Calendar.current.date(byAdding: .day, value: -current.span.pageDays, to: current.start)
            else { return nil }
            return page(start: start, span: current.span)
        }

        func pageViewController(_ pageViewController: UIPageViewController,
                                viewControllerAfter viewController: UIViewController) -> UIViewController? {
            guard let current = viewController as? DayPageController,
                  let start = Calendar.current.date(byAdding: .day, value: current.span.pageDays, to: current.start)
            else { return nil }
            return page(start: start, span: current.span)
        }

        func pageViewController(_ pageViewController: UIPageViewController,
                                willTransitionTo pendingViewControllers: [UIViewController]) {
            isTurning = true
        }

        func pageViewController(_ pageViewController: UIPageViewController, didFinishAnimating finished: Bool,
                                previousViewControllers: [UIViewController], transitionCompleted completed: Bool) {
            isTurning = false
            if completed, let current = pageViewController.viewControllers?.first as? DayPageController {
                state.pageDidChange(to: current.start)
                store.prune(around: current.start)
            }
            if jumpWaiting {
                apply(jump: state.jump)
            }
        }
    }
}

/// One page: the 3 Days header row, if any, over a vertical scroll of the
/// day grid. The grid is SwiftUI and takes no touches. UIKit handles them on
/// the scroll view: one tap recogniser and one long-press menu, both finding
/// the event from the frames, so nothing on the events gets in the way of
/// scrolling.
final class DayPageController: UIViewController, UIScrollViewDelegate, UIContextMenuInteractionDelegate,
    UIDragInteractionDelegate, UIDropInteractionDelegate {
    let start: Date
    let span: MyDayState.Span
    private let state: MyDayState
    private let boxes: [DayBox]
    /// For a tap on a reminder (build 5E).
    private let store: DayStore
    private let metrics: GridMetrics
    private let perform: (EventAction, DayItem) -> Void
    private let create: (Date) -> Void
    private let scrollView = UIScrollView()
    private var grid: UIHostingController<PageGrid>?
    private var header: UIView?
    /// The new plan lifted by the menu on empty time, kept alive while shown.
    private var newPlanPreview: UIImageView?
    private static let newPlanPrefix = "new|"

    /// Room above 00:00 and below the last hour, so the first label is not cut off.
    private static let inset: CGFloat = 8

    init(start: Date, span: MyDayState.Span, state: MyDayState, store: DayStore,
         perform: @escaping (EventAction, DayItem) -> Void, create: @escaping (Date) -> Void) {
        self.start = start
        self.span = span
        self.state = state
        self.perform = perform
        self.create = create
        let days = (0..<span.pageDays).compactMap { Calendar.current.date(byAdding: .day, value: $0, to: start) }
        boxes = days.map { store.box(for: $0) }
        self.store = store
        metrics = span == .threeDays ? .phoneThreeDays : .phoneDay
        let style: EventBox.Style = span == .threeDays ? .phoneThreeDays : .phoneDay
        self.style = style
        self.mark = store.changing
        self.ticks = store.ticks
        super.init(nibName: nil, bundle: nil)
    }

    private let style: EventBox.Style
    private let mark: ChangeMark
    private let ticks: ReminderTicks

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear

        scrollView.delegate = self
        scrollView.backgroundColor = .clear
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.contentInset = UIEdgeInsets(top: Self.inset, left: 0, bottom: Self.inset, right: 0)
        scrollView.alwaysBounceVertical = true
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scrollView)

        let grid = UIHostingController(rootView: PageGrid(boxes: boxes, metrics: metrics, state: state,
                                                          mark: mark, ticks: ticks, style: style))
        grid.safeAreaRegions = []
        grid.view.backgroundColor = .clear
        // Touches go to the scroll view: scrolling, the tap and the menu.
        grid.view.isUserInteractionEnabled = false
        grid.view.translatesAutoresizingMaskIntoConstraints = false
        addChild(grid)
        scrollView.addSubview(grid.view)
        grid.didMove(toParent: self)
        self.grid = grid

        var constraints = [
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            grid.view.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
            grid.view.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
            grid.view.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            grid.view.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            grid.view.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor),
            grid.view.heightAnchor.constraint(equalToConstant: metrics.dayHeight),
        ]

        if span == .threeDays {
            let gridX = metrics.labelWidth + metrics.gap
            let header = UIHostingController(rootView: PageHeader(days: boxes.map(\.day), leading: gridX))
            header.safeAreaRegions = []
            header.view.backgroundColor = .clear
            header.view.translatesAutoresizingMaskIntoConstraints = false
            addChild(header)
            view.addSubview(header.view)
            header.didMove(toParent: self)
            // The header's SwiftUI buttons never fired inside the pager (build
            // V0, cause not found): the day is worked out from the tap's x instead.
            let tap = UITapGestureRecognizer(target: self, action: #selector(headerTapped(_:)))
            header.view.addGestureRecognizer(tap)
            self.header = header.view
            constraints += [
                header.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                header.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                header.view.topAnchor.constraint(equalTo: view.topAnchor),
                header.view.heightAnchor.constraint(equalToConstant: PageHeader.height),
                // The mockup: 12 between blocks, the grid pulled up by 6.
                scrollView.topAnchor.constraint(equalTo: header.view.bottomAnchor, constant: 6),
            ]
        } else {
            constraints.append(scrollView.topAnchor.constraint(equalTo: view.topAnchor))
        }
        NSLayoutConstraint.activate(constraints)

        // The single tap does not wait for a possible second one: on an event
        // it opens at once, on empty time it only clears the selection, so the
        // first tap of a double tap does no harm.
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped(_:)))
        scrollView.addGestureRecognizer(tap)
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(doubleTapped(_:)))
        doubleTap.numberOfTapsRequired = 2
        scrollView.addGestureRecognizer(doubleTap)
        scrollView.addInteraction(UIContextMenuInteraction(delegate: self))
        // The system's drag, on the same view as the menu: holding lifts the
        // plan and shows the menu, moving the finger closes the menu and
        // drags (decision 2026-11-24). The scroll view scrolls by itself near
        // its edges during a system drag. Off by default on iPhone.
        let drag = UIDragInteraction(delegate: self)
        drag.isEnabled = true
        scrollView.addInteraction(drag)
        scrollView.addInteraction(UIDropInteraction(delegate: self))
    }

    override func viewIsAppearing(_ animated: Bool) {
        super.viewIsAppearing(animated)
        view.layoutIfNeeded()
        showSharedHour()
    }

    /// Every page opens on the hour the last one was left at.
    private func showSharedHour() {
        let hour = state.topHour ?? firstHour()
        state.topHour = hour
        let lowest = -Self.inset
        let highest = max(metrics.dayHeight + Self.inset - scrollView.bounds.height, lowest)
        let y = min(max(CGFloat(hour) * metrics.hourHeight - Self.inset, lowest), highest)
        scrollView.setContentOffset(CGPoint(x: 0, y: y), animated: false)
    }

    /// The first time My day opens: an hour before now on today's page,
    /// otherwise an hour before the earliest event, or 08:00. As on the Mac.
    private func firstHour() -> Double {
        let calendar = Calendar.current
        if boxes.contains(where: { calendar.isDateInToday($0.day) }) {
            return Double(max(calendar.component(.hour, from: Date()) - 1, 0))
        }
        let hours = boxes.compactMap { box in
            box.entries.first.map { calendar.component(.hour, from: max($0.item.interval.start, box.day)) }
        }
        if let first = hours.min() {
            return Double(max(first - 1, 0))
        }
        return 8
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        // Only the person's own scrolling moves the shared hour, not a page
        // being set up.
        guard scrollView.isTracking || scrollView.isDragging || scrollView.isDecelerating else { return }
        state.topHour = Double((scrollView.contentOffset.y + Self.inset) / metrics.hourHeight)
    }

    // MARK: Finding the event under a finger

    private func hitMap() -> GridHitMap? {
        guard let gridView = grid?.view else { return nil }
        return GridHitMap(days: boxes.map(\.entries), dayStarts: boxes.map(\.day), metrics: metrics,
                          totalWidth: gridView.bounds.width)
    }

    private func item(withID id: String) -> DayItem? {
        for box in boxes {
            if let entry = box.entries.first(where: { $0.id == id }) { return entry.item }
        }
        return nil
    }

    /// A tap selects the event and opens Holds' own details (build E);
    /// a tap on empty time clears the selection.
    @objc private func tapped(_ recognizer: UITapGestureRecognizer) {
        guard let gridView = grid?.view, let map = hitMap() else { return }
        // A reminder lies over the events at its time (build 5E).
        let point = recognizer.location(in: gridView)
        if let hit = reminderUnder(point, in: gridView) {
            state.selectedKey = nil
            // In Day the circle and 44 pt around it tick the reminder (build 5F);
            // 3 Days is too narrow for that, a tap there opens the sheet.
            if !hit.compact, point.x <= hit.rect.minX + ReminderLook.tickZone {
                store.tickReminder?(hit.reminder)
            } else {
                store.openReminder?(hit.reminder)
            }
            return
        }
        let id = map.id(at: recognizer.location(in: gridView))
        state.selectedKey = id
        if let id, let item = item(withID: id), item.ref != nil {
            perform(.showDetails, item)
        }
    }

    /// The reminder under a point, the last drawn first, with its row and
    /// whether the row is the narrow one of 3 Days.
    private func reminderUnder(_ point: CGPoint, in gridView: UIView)
        -> (reminder: ReminderItem, rect: CGRect, compact: Bool)? {
        let width = metrics.dayWidth(total: gridView.bounds.width, days: boxes.count)
        let compact = ReminderLook.isCompact(dayWidth: width)
        for (index, box) in boxes.enumerated() {
            for reminder in box.reminders.reversed() {
                let rect = ReminderLook.rect(for: reminder, dayStart: box.day, dayIndex: index, dayWidth: width,
                                             metrics: metrics)
                // 44 pt tall in Day: the row is 22 pt, so 11 pt above and below.
                let reach: CGFloat = compact ? -4 : -11
                if rect.insetBy(dx: 0, dy: reach).contains(point) { return (reminder, rect, compact) }
            }
        }
        return nil
    }

    /// A double tap on empty time: a new plan there, straight in the editor.
    @objc private func doubleTapped(_ recognizer: UITapGestureRecognizer) {
        guard let gridView = grid?.view, let map = hitMap() else { return }
        let point = recognizer.location(in: gridView)
        guard map.id(at: point, slop: 0) == nil, let slot = slot(at: point) else { return }
        state.selectedKey = nil
        create(slot.start)
    }

    /// The quarter hour and day under a point on empty time, or nil over the hour labels.
    private func slot(at point: CGPoint) -> (start: Date, index: Int)? {
        guard let gridView = grid?.view else { return nil }
        let x = point.x - (metrics.labelWidth + metrics.gap)
        guard x >= 0, point.y >= 0, point.y < metrics.dayHeight else { return nil }
        let width = metrics.dayWidth(total: gridView.bounds.width, days: boxes.count)
        let index = min(Int(x / width), boxes.count - 1)
        let minutes = metrics.minutes(atY: point.y)
        guard let start = Calendar.current.date(byAdding: .minute, value: minutes, to: boxes[index].day) else {
            return nil
        }
        return (start, index)
    }

    @objc private func headerTapped(_ recognizer: UITapGestureRecognizer) {
        guard let header else { return }
        let gridX = metrics.labelWidth + metrics.gap
        let x = recognizer.location(in: header).x - gridX
        guard x >= 0 else { return }
        let width = metrics.dayWidth(total: header.bounds.width, days: boxes.count)
        let index = min(Int(x / width), boxes.count - 1)
        state.openDay(boxes[index].day)
    }

    // MARK: Long-press menu

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                                configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
        guard let gridView = grid?.view, let map = hitMap(), let view = interaction.view else { return nil }
        let point = view.convert(location, to: gridView)
        guard let id = map.id(at: point), let item = item(withID: id) else {
            return newPlanMenu(at: point)
        }
        state.selectedKey = id
        return UIContextMenuConfiguration(identifier: id as NSString, previewProvider: nil) { [weak self] _ in
            EventMenu.uiMenu(for: item) { action in self?.perform(action, item) }
        }
    }

    /// Long press on empty time: a new hour-long plan lifts, with one line.
    private func newPlanMenu(at point: CGPoint) -> UIContextMenuConfiguration? {
        guard let slot = slot(at: point) else { return nil }
        state.selectedKey = nil
        let start = slot.start
        let identifier = "\(Self.newPlanPrefix)\(slot.index)|\(start.timeIntervalSinceReferenceDate)"
        return UIContextMenuConfiguration(identifier: identifier as NSString, previewProvider: nil) { [weak self] _ in
            UIMenu(children: [
                UIAction(title: "New plan at \(ClockText.time(start))", image: UIImage(systemName: "plus")) { _ in
                    self?.create(start)
                },
            ])
        }
    }

    /// The new plan's place in the grid, from the menu's identifier.
    private func newPlanFrame(_ id: String) -> (rect: CGRect, start: Date)? {
        guard id.hasPrefix(Self.newPlanPrefix), let gridView = grid?.view else { return nil }
        let parts = id.dropFirst(Self.newPlanPrefix.count).split(separator: "|")
        guard parts.count == 2, let index = Int(parts[0]), index < boxes.count,
              let seconds = Double(parts[1]) else { return nil }
        let start = Date(timeIntervalSinceReferenceDate: seconds)
        let width = metrics.dayWidth(total: gridView.bounds.width, days: boxes.count)
        let rect = metrics.rect(for: Interval(start: start, end: start.addingTimeInterval(3600)),
                                dayStart: boxes[index].day, width: width)
            .offsetBy(dx: CGFloat(index) * width, dy: 0)
        return (rect, start)
    }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                                willDisplayMenuFor configuration: UIContextMenuConfiguration,
                                animator: (any UIContextMenuInteractionAnimating)?) {
        guard let id = configuration.identifier as? NSString else { return }
        let key = id as String
        if !key.hasPrefix(Self.newPlanPrefix) { state.liftedKey = key }
    }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                                willEndFor configuration: UIContextMenuConfiguration,
                                animator: (any UIContextMenuInteractionAnimating)?) {
        // The plan shows again as soon as the menu starts to close: the lifted
        // picture flies back onto it and lands exactly on top. Waiting for the
        // end of that animation left the spot empty for a moment (builds V1, V2).
        state.liftedKey = nil
        animator?.addCompletion { [weak self] in self?.newPlanPreview = nil }
        if animator == nil { newPlanPreview = nil }
    }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                                configuration: UIContextMenuConfiguration,
                                highlightPreviewForItemWithIdentifier identifier: any NSCopying) -> UITargetedPreview? {
        preview(for: identifier)
    }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                                configuration: UIContextMenuConfiguration,
                                dismissalPreviewForItemWithIdentifier identifier: any NSCopying) -> UITargetedPreview? {
        preview(for: identifier)
    }

    // MARK: Dragging a plan (build D0 within its day, D1 across the days of the page)

    private struct DragStart {
        let key: String
        let item: DayItem
        let info: MoveInfo
        /// The plan's own day on the page.
        let dayIndex: Int
        /// Where the finger was in the grid when the drag began.
        let touchY: CGFloat
    }
    private var dragStart: DragStart?
    /// The last place shown, for the drop animation: the new start and its day.
    private var dropStart: (start: Date, index: Int)?
    private let tick = UISelectionFeedbackGenerator()

    /// Only plans Holds may move can be dragged: not work meetings, not
    /// plans with guests, not read-only calendars (the same rule as the menu).
    func dragInteraction(_ interaction: UIDragInteraction, itemsForBeginning session: UIDragSession) -> [UIDragItem] {
        guard let gridView = grid?.view, let map = hitMap() else { return [] }
        let point = session.location(in: gridView)
        guard let id = map.id(at: point, slop: 0), let item = item(withID: id), let info = item.move,
              let index = boxes.firstIndex(where: { $0.entries.contains { $0.id == id } })
        else { return [] }
        dragStart = DragStart(key: id, item: item, info: info, dayIndex: index, touchY: point.y)
        dropStart = nil
        let dragItem = UIDragItem(itemProvider: NSItemProvider())
        dragItem.localObject = id as NSString
        return [dragItem]
    }

    func dragInteraction(_ interaction: UIDragInteraction, previewForLifting item: UIDragItem,
                         session: UIDragSession) -> UITargetedDragPreview? {
        guard let id = item.localObject as? NSString, let lift = liftPicture(for: id as String) else { return nil }
        let parameters = UIDragPreviewParameters()
        parameters.backgroundColor = .clear
        parameters.visiblePath = UIBezierPath(roundedRect: lift.view.bounds, cornerRadius: style.cornerRadius)
        return UITargetedDragPreview(view: lift.view, parameters: parameters,
                                     target: UIDragPreviewTarget(container: lift.container, center: lift.center))
    }

    /// Plans never leave Holds.
    func dragInteraction(_ interaction: UIDragInteraction,
                         sessionIsRestrictedToDraggingApplication session: UIDragSession) -> Bool {
        true
    }

    func dragInteraction(_ interaction: UIDragInteraction, sessionWillBegin session: UIDragSession) {
        guard let start = dragStart else { return }
        state.liftedKey = nil
        state.selectedKey = start.key
        state.dragMove = MyDayState.DragMove(key: start.key, info: start.info, newStart: start.info.occurrenceStart)
        tick.prepare()
    }

    func dragInteraction(_ interaction: UIDragInteraction, session: UIDragSession,
                         didEndWith operation: UIDropOperation) {
        dragStart = nil
        state.dragMove = nil
    }

    func dropInteraction(_ interaction: UIDropInteraction, canHandle session: UIDropSession) -> Bool {
        session.localDragSession != nil && dragStart != nil
    }

    func dropInteraction(_ interaction: UIDropInteraction, sessionDidUpdate session: UIDropSession) -> UIDropProposal {
        guard let start = dragStart, let gridView = grid?.view else { return UIDropProposal(operation: .cancel) }
        let newStart = dragTarget(session.location(in: gridView), start).start
        let move = MyDayState.DragMove(key: start.key, info: start.info, newStart: newStart)
        if state.dragMove != move {
            if state.dragMove != nil { tick.selectionChanged() }
            state.dragMove = move
        }
        return UIDropProposal(operation: .move)
    }

    /// Off the grid: the plan goes back to its time if dropped there.
    func dropInteraction(_ interaction: UIDropInteraction, sessionDidExit session: UIDropSession) {
        guard let start = dragStart else { return }
        state.dragMove = MyDayState.DragMove(key: start.key, info: start.info, newStart: start.info.occurrenceStart)
    }

    /// The drop goes the way of "Move 15 minutes later": the question for a
    /// repeating plan, then the 10-second undo ring. Nothing is written here.
    func dropInteraction(_ interaction: UIDropInteraction, performDrop session: UIDropSession) {
        guard let start = dragStart, let gridView = grid?.view else { return }
        let target = dragTarget(session.location(in: gridView), start)
        let newStart = target.start
        dropStart = target
        state.dragMove = nil
        guard abs(newStart.timeIntervalSince(start.info.occurrenceStart)) >= 60 else { return }
        perform(.moveTo(newStart), start.item)
    }

    /// The lifted plan settles onto its new place.
    func dropInteraction(_ interaction: UIDropInteraction, previewForDropping item: UIDragItem,
                         withDefault defaultPreview: UITargetedDragPreview) -> UITargetedDragPreview? {
        guard let start = dragStart, let gridView = grid?.view else { return nil }
        let newStart = dropStart?.start ?? start.info.occurrenceStart
        let index = dropStart?.index ?? start.dayIndex
        let width = metrics.dayWidth(total: gridView.bounds.width, days: boxes.count)
        let duration = start.info.occurrenceEnd.timeIntervalSince(start.info.occurrenceStart)
        let rect = metrics.rect(for: Interval(start: newStart, end: newStart.addingTimeInterval(duration)),
                                dayStart: boxes[index].day, width: width)
            .offsetBy(dx: CGFloat(index) * width, dy: 0)
        return defaultPreview.retargetedPreview(
            with: UIDragPreviewTarget(container: gridView, center: CGPoint(x: rect.midX, y: rect.midY)))
    }

    /// The new start under the finger. The day is the column under the
    /// finger (in Day, always the plan's own); the time is the vertical drag
    /// distance in whole quarter hours, kept inside that day, as on the Mac.
    /// Moving to another day keeps the clock time, so the plan lands level
    /// with the finger.
    private func dragTarget(_ point: CGPoint, _ start: DragStart) -> (start: Date, index: Int) {
        let index = dayIndex(atX: point.x)
        let duration = start.info.occurrenceEnd.timeIntervalSince(start.info.occurrenceStart)
        let base = Calendar.current.date(byAdding: .day, value: index - start.dayIndex,
                                         to: start.info.occurrenceStart) ?? start.info.occurrenceStart
        let shift = metrics.clamp(minutes: metrics.snappedMinutes(forDistance: point.y - start.touchY),
                                  start: base, end: base.addingTimeInterval(duration),
                                  dayStart: boxes[index].day)
        return (base.addingTimeInterval(Double(shift) * 60), index)
    }

    /// The day column under a point; over the hour labels, the first day.
    private func dayIndex(atX pointX: CGFloat) -> Int {
        guard boxes.count > 1, let gridView = grid?.view else { return 0 }
        let x = pointX - (metrics.labelWidth + metrics.gap)
        let width = metrics.dayWidth(total: gridView.bounds.width, days: boxes.count)
        guard x > 0, width > 0 else { return 0 }
        return min(Int(x / width), boxes.count - 1)
    }

    /// A picture of one event as it is drawn in the grid, for lifting it.
    private func liftPicture(for id: String) -> (view: UIView, container: UIView, center: CGPoint)? {
        guard let gridView = grid?.view,
              let frame = hitMap()?.frames.first(where: { $0.id == id })?.rect else { return nil }
        let picture = gridView.resizableSnapshotView(from: frame, afterScreenUpdates: false, withCapInsets: .zero)
            ?? UIView(frame: CGRect(origin: .zero, size: frame.size))
        return (picture, gridView, CGPoint(x: frame.midX, y: frame.midY))
    }

    /// The event alone lifts, not the whole page: a picture of its frame.
    /// On empty time, the new plan lifts as a dashed hour.
    private func preview(for identifier: any NSCopying) -> UITargetedPreview? {
        guard let id = identifier as? NSString, let gridView = grid?.view else { return nil }
        if let plan = newPlanFrame(id as String) {
            // Drawn to a picture first: a SwiftUI view outside the window came
            // out empty in the preview, with only a dashed line (build V1).
            let renderer = ImageRenderer(content: NewPlanBox(start: plan.start, style: style)
                .frame(width: plan.rect.width, height: plan.rect.height))
            renderer.scale = gridView.traitCollection.displayScale
            let picture = newPlanPreview ?? UIImageView()
            picture.image = renderer.uiImage
            picture.frame = CGRect(origin: .zero, size: plan.rect.size)
            newPlanPreview = picture
            let parameters = UIPreviewParameters()
            // The mockup's dark base under the dashed outline (#24282B).
            parameters.backgroundColor = UIColor(red: 36 / 255, green: 40 / 255, blue: 43 / 255, alpha: 1)
            parameters.visiblePath = UIBezierPath(roundedRect: picture.bounds, cornerRadius: style.cornerRadius)
            let target = UIPreviewTarget(container: gridView, center: CGPoint(x: plan.rect.midX, y: plan.rect.midY))
            return UITargetedPreview(view: picture, parameters: parameters, target: target)
        }
        guard let frame = hitMap()?.frames.first(where: { $0.id == id as String })?.rect else { return nil }
        let picture = gridView.resizableSnapshotView(from: frame, afterScreenUpdates: false, withCapInsets: .zero)
            ?? UIView(frame: CGRect(origin: .zero, size: frame.size))
        let parameters = UIPreviewParameters()
        parameters.backgroundColor = .clear
        parameters.visiblePath = UIBezierPath(roundedRect: CGRect(origin: .zero, size: frame.size),
                                              cornerRadius: style.cornerRadius)
        let target = UIPreviewTarget(container: gridView, center: CGPoint(x: frame.midX, y: frame.midY))
        return UITargetedPreview(view: picture, parameters: parameters, target: target)
    }
}

/// The grid of one page: background picture, events, the line at now.
struct PageGrid: View {
    let boxes: [DayBox]
    let metrics: GridMetrics
    let state: MyDayState
    let mark: ChangeMark
    let ticks: ReminderTicks
    let style: EventBox.Style

    var body: some View {
        GeometryReader { geometry in
            let width = metrics.dayWidth(total: geometry.size.width, days: boxes.count)
            let gridX = metrics.labelWidth + metrics.gap
            ZStack(alignment: .topLeading) {
                DayGridBackground(metrics: metrics, days: boxes.map(\.day), style: .phone)
                ForEach(Array(boxes.enumerated()), id: \.element.day) { index, box in
                    DayEvents(box: box, index: index, pageBoxes: boxes, metrics: metrics, dayWidth: width,
                              state: state, mark: mark, ticks: ticks, style: style)
                    if Calendar.current.isDateInToday(box.day) {
                        PhoneNowLine(dayStart: box.day, hourHeight: metrics.hourHeight,
                                     x: gridX + CGFloat(index) * width, width: width)
                    }
                }
            }
            .frame(width: geometry.size.width, height: metrics.dayHeight, alignment: .topLeading)
        }
        .frame(height: metrics.dayHeight)
    }
}

/// One day's events. A view of its own: a new selection, a day read again or
/// a plan counting down redraws these, not the background.
private struct DayEvents: View {
    let box: DayBox
    let index: Int
    /// Every day of the page, for the title of a plan moving in from another day.
    let pageBoxes: [DayBox]
    let metrics: GridMetrics
    let dayWidth: CGFloat
    let state: MyDayState
    let mark: ChangeMark
    let ticks: ReminderTicks
    let style: EventBox.Style

    var body: some View {
        let selected = state.selectedKey
        let lifted = state.liftedKey
        let changing = mark.info
        let dragged = state.dragMove?.key
        ZStack(alignment: .topLeading) {
            ForEach(box.entries) { entry in
                let rect = metrics.frame(for: entry, dayStart: box.day, dayIndex: index, dayWidth: dayWidth)
                let isSelected = selected == entry.id
                let isChanging = (changing != nil && entry.item.move == changing) || dragged == entry.id
                EventBox(item: entry.item, height: rect.height, appearance: isChanging ? .ghost : .normal,
                         isSelected: isSelected && !isChanging, style: style)
                    .frame(width: rect.width, height: rect.height)
                    .animation(.easeOut(duration: 0.12), value: isSelected)
                    .opacity(lifted == entry.id ? 0 : 1)
                    .offset(x: rect.minX, y: rect.minY)
            }
            if let moved = movedHere {
                let rect = metrics.rect(for: moved.interval, dayStart: box.day, width: dayWidth)
                    .offsetBy(dx: CGFloat(index) * dayWidth, dy: 0)
                EventBox(item: moved, height: rect.height, appearance: .moving, style: style)
                    .frame(width: rect.width, height: rect.height)
                    .offset(x: rect.minX, y: rect.minY)
            }
            // Reminders over the events, at their time (build 5E).
            ForEach(box.reminders) { reminder in
                let rect = ReminderLook.rect(for: reminder, dayStart: box.day, dayIndex: index,
                                             dayWidth: dayWidth, metrics: metrics)
                ReminderChip(reminder: reminder, compact: ReminderLook.isCompact(dayWidth: dayWidth),
                             done: ticks.isOn(reminder.id))
                    .frame(width: rect.width, height: rect.height)
                    .offset(x: rect.minX, y: rect.minY)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// A plan moving onto this day, drawn at its new time until the move is written.
    private var movedHere: DayItem? {
        let info: MoveInfo
        let newStart: Date
        var newEnd: Date?
        var newTitle: String?
        if let drag = state.dragMove {
            guard drag.newStart != drag.info.occurrenceStart else { return nil }
            info = drag.info
            newStart = drag.newStart
        } else if let markInfo = mark.info, let markStart = mark.newStart {
            info = markInfo
            newStart = markStart
            // An edit from the editor brings its own end and title (build E).
            newEnd = mark.newEnd
            newTitle = mark.newTitle
        } else {
            return nil
        }
        let dayEnd = Calendar.current.date(byAdding: .day, value: 1, to: box.day) ?? box.day.addingTimeInterval(86_400)
        guard newStart >= box.day, newStart < dayEnd else { return nil }
        let end = newEnd ?? newStart.addingTimeInterval(info.occurrenceEnd.timeIntervalSince(info.occurrenceStart))
        // The plan may come from another day of the page (build D1).
        let title = newTitle ?? pageBoxes.flatMap(\.entries).first { $0.item.move == info }?.item.title ?? ""
        return DayItem(kind: .personal(.pending), title: title, interval: Interval(start: newStart, end: end),
                       isAllDay: false)
    }
}

/// The new plan lifted by the menu on empty time: a dashed hour with its
/// times, as in the mockup.
struct NewPlanBox: View {
    let start: Date
    let style: EventBox.Style

    var body: some View {
        let tint = HoldsPalette.hold(.dark)
        VStack(alignment: .leading, spacing: 0) {
            Text("New plan")
                .font(.system(size: style.titleSize, weight: style.titleWeight))
                .kerning(style.titleKerning)
                .foregroundStyle(tint.title)
                .lineLimit(1)
            Text(ClockText.range(start, start.addingTimeInterval(3600)))
                .font(.system(size: style.detailSize))
                .foregroundStyle(tint.detail)
                .lineLimit(1)
        }
        .padding(.leading, style.leading)
        .padding(.trailing, style.trailing)
        .padding(.top, style.top)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .overlay {
            RoundedRectangle(cornerRadius: style.cornerRadius)
                .stroke(tint.bar.opacity(0.78), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
        }
    }
}

/// The red line at now across today's column, as in the mockups: 1.5 points,
/// starting 3 points left of the column, with an 8-point dot.
private struct PhoneNowLine: View {
    let dayStart: Date
    let hourHeight: CGFloat
    let x: CGFloat
    let width: CGFloat

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let y = CGFloat(context.date.timeIntervalSince(dayStart) / 3600) * hourHeight
            ZStack(alignment: .topLeading) {
                Rectangle()
                    .fill(HoldsPalette.nowRed)
                    .frame(width: width + 3, height: 1.5)
                    .offset(x: x - 3, y: y)
                Circle()
                    .fill(HoldsPalette.nowRed)
                    .frame(width: 8, height: 8)
                    .offset(x: x - 4.5, y: y - 3.5)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}

/// The row of days above the 3 Days grid: weekday and number, today in a
/// sage circle. Taps are handled by the page, which opens that day as Day.
struct PageHeader: View {
    static let height: CGFloat = 46

    let days: [Date]
    /// Where the first day's column starts: the width of the hour labels.
    let leading: CGFloat

    var body: some View {
        HStack(spacing: 0) {
            Color.clear.frame(width: leading)
            ForEach(days, id: \.self) { day in
                let isToday = Calendar.current.isDateInToday(day)
                VStack(spacing: 2) {
                    Text(day.formatted(.dateTime.weekday(.abbreviated)))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(HoldsPalette.rgb(235, 235, 245, 0.62))
                    Text(day.formatted(.dateTime.day()))
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(.white)
                        .frame(width: 26, height: 26)
                        .background {
                            if isToday {
                                Circle().fill(LinearGradient(
                                    colors: [HoldsPalette.rgb(111, 168, 153), HoldsPalette.rgb(84, 138, 125)],
                                    startPoint: .top, endPoint: .bottom))
                            }
                        }
                }
                .frame(maxWidth: .infinity, minHeight: Self.height)
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Open \(day.formatted(.dateTime.weekday(.abbreviated).day())) as a day")
                .accessibilityAddTraits(.isButton)
            }
        }
    }
}
