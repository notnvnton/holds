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
    /// A reminder being dragged (build 6L): faded at its time and drawn
    /// with a dashed edge at the quarter hour under the finger.
    struct ReminderDrag: Equatable {
        let id: String
        let newDue: Date
    }
    var reminderDrag: ReminderDrag?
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
    UIDragInteractionDelegate, UIDropInteractionDelegate, UIGestureRecognizerDelegate {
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
    /// The row above the grid: where the person works, the all-day events.
    private var strip: UIView?
    private let stripFold = StripFold()
    private let stripHits = StripHits()
    /// All-day chips a day shows before "+N" (mockup S10nStripViews).
    private var stripFit: Int { span == .threeDays ? 1 : 3 }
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

    /// Build 6D.2: the reminders at one time unfolded from "+N", drawn by
    /// `ReminderFoldPanel` in a box over the grid that takes no touches.
    private struct Fold {
        let dayIndex: Int
        let ids: [String]
        /// In the grid's coordinates.
        let frame: CGRect
    }
    private var fold: Fold?
    private var foldView: UIView?
    private var foldPanel: UIHostingController<ReminderFoldPanel>?
    /// The soft light on a circle while a finger rests on it.
    private let glow = UIView()
    private var pressStart: CGPoint?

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

        var stripTop = view.topAnchor
        var gridGap: CGFloat = 0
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
            ]
            stripTop = header.view.bottomAnchor
            // The mockup: 12 between blocks, the grid pulled up by 6.
            gridGap = 6
        }
        let strip = makeStrip()
        constraints += [
            strip.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            strip.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            strip.topAnchor.constraint(equalTo: stripTop),
            scrollView.topAnchor.constraint(equalTo: strip.bottomAnchor, constant: gridGap),
        ]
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
        // Build 6D.2: the glow while a finger rests on a circle. A press that
        // begins at once and runs beside the scroll, the tap and the menu,
        // never instead of them.
        let press = UILongPressGestureRecognizer(target: self, action: #selector(pressed(_:)))
        press.minimumPressDuration = 0
        press.cancelsTouchesInView = false
        press.delaysTouchesEnded = false
        press.delegate = self
        scrollView.addGestureRecognizer(press)
        glow.isUserInteractionEnabled = false
        glow.alpha = 0
        scrollView.addSubview(glow)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        closeFold(animated: false)
        hideGlow()
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        true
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
        return GridHitMap(days: boxes.map { $0.sharedEntries(metrics) }, dayStarts: boxes.map(\.day), metrics: metrics,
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
        // Build 6D.2: an unfolded list takes the tap; a tap elsewhere only
        // folds it, as a tap outside a popover closes it.
        if let fold {
            if fold.frame.contains(point) {
                tapInFold(point, fold)
            } else {
                closeFold(animated: true)
            }
            return
        }
        if let more = moreUnder(point, in: gridView, reach: false) {
            openFold(more.more, dayIndex: more.index)
            return
        }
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
        if let more = moreUnder(point, in: gridView, reach: true) {
            openFold(more.more, dayIndex: more.index)
            return
        }
        let id = map.id(at: recognizer.location(in: gridView))
        state.selectedKey = id
        if let id, let item = item(withID: id), item.hasDetails {
            perform(.showDetails, item)
        }
    }

    /// The reminder under a point, the last drawn first, with its row and
    /// whether the row is the narrow one of 3 Days.
    private func reminderUnder(_ point: CGPoint, in gridView: UIView)
        -> (reminder: ReminderItem, rect: CGRect, compact: Bool)? {
        let width = metrics.dayWidth(total: gridView.bounds.width, days: boxes.count)
        let compact = ReminderLook.isCompact(dayWidth: width)
        // Build 6D.1: rows can now stand side by side, so a row hit directly
        // wins before the taller touch area of a neighbour.
        let reach: CGFloat = compact ? -4 : -11
        for inset in [CGFloat(0), reach] {
            for (index, box) in boxes.enumerated() {
                let rows = ReminderLook.layout(box.reminders, dayStart: box.day, dayIndex: index, dayWidth: width,
                                               metrics: metrics, events: box.entries).rows
                for row in rows.reversed() {
                    // 44 pt tall in Day: the row is 22 pt, so 11 pt above and below.
                    if row.rect.insetBy(dx: 0, dy: inset).contains(point) {
                        return (row.reminder, row.rect, ReminderLook.isCompact(dayWidth: row.rect.width))
                    }
                }
            }
        }
        return nil
    }

    // MARK: The list that unfolds from "+N" (build 6D.2)

    /// The "+N" or "2 reminders" under a point, with its day on the page.
    /// With `reach`, 44 points tall in Day, as the rows.
    private func moreUnder(_ point: CGPoint, in gridView: UIView, reach: Bool) -> (more: ReminderMore, index: Int)? {
        let width = metrics.dayWidth(total: gridView.bounds.width, days: boxes.count)
        let inset: CGFloat = reach ? (ReminderLook.isCompact(dayWidth: width) ? -4 : -11) : 0
        for (index, box) in boxes.enumerated() {
            let more = ReminderLook.layout(box.reminders, dayStart: box.day, dayIndex: index, dayWidth: width,
                                           metrics: metrics, events: box.entries).more
            if let hit = more.first(where: { $0.rect.insetBy(dx: 0, dy: inset).contains(point) }) {
                return (hit, index)
            }
        }
        return nil
    }

    /// The list grows down from the chip, 0.25 s, over the events, wider
    /// than a 3 Days column and kept on screen (mockup S6d2Reminders, 4).
    private func openFold(_ more: ReminderMore, dayIndex: Int) {
        guard let gridView = grid?.view, let first = more.reminders.first else { return }
        closeFold(animated: false)
        state.selectedKey = nil
        let total = gridView.bounds.width
        let width = min(ReminderFoldPanel.width, total - 16)
        let x = max(8, min(more.groupRect.minX, total - width - 8))
        let height = ReminderFoldPanel.height(rows: more.reminders.count)
        let y = max(0, min(more.groupRect.minY, metrics.dayHeight - height))
        let frame = CGRect(x: x, y: y, width: width, height: height)
        let ids = more.reminders.map(\.id)

        let panel = UIHostingController(rootView: ReminderFoldPanel(box: boxes[dayIndex], ids: ids, due: first.due,
                                                                     ticks: ticks))
        panel.safeAreaRegions = []
        panel.view.backgroundColor = .clear
        panel.view.isUserInteractionEnabled = false
        // Laid out once at its full size; the clip grows over it.
        panel.view.frame = CGRect(origin: .zero, size: frame.size)

        let dark = traitCollection.userInterfaceStyle == .dark
        let container = UIView(frame: CGRect(x: x, y: y, width: width, height: max(more.rect.height, 1)))
        container.isUserInteractionEnabled = false
        container.backgroundColor = dark ? UIColor(red: 44 / 255, green: 45 / 255, blue: 50 / 255, alpha: 1) : .white
        container.layer.cornerRadius = 12
        container.layer.cornerCurve = .continuous
        container.layer.borderWidth = 0.5
        container.layer.borderColor = (dark ? UIColor.white.withAlphaComponent(0.16)
                                            : UIColor.black.withAlphaComponent(0.12)).cgColor
        container.layer.shadowColor = UIColor.black.cgColor
        container.layer.shadowOpacity = dark ? 0.45 : 0.18
        container.layer.shadowRadius = 14
        container.layer.shadowOffset = CGSize(width: 0, height: 6)
        container.alpha = 0
        let clip = UIView(frame: container.bounds)
        clip.clipsToBounds = true
        clip.layer.cornerRadius = 12
        clip.layer.cornerCurve = .continuous
        clip.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        clip.addSubview(panel.view)
        container.addSubview(clip)

        addChild(panel)
        scrollView.addSubview(container)
        panel.didMove(toParent: self)
        scrollView.bringSubviewToFront(glow)
        foldView = container
        foldPanel = panel
        fold = Fold(dayIndex: dayIndex, ids: ids, frame: frame)
        UIView.animate(withDuration: 0.25, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) {
            container.frame = frame
            container.alpha = 1
        }
        watchFold()
    }

    private func closeFold(animated: Bool) {
        guard let container = foldView else {
            fold = nil
            return
        }
        let panel = foldPanel
        fold = nil
        foldView = nil
        foldPanel = nil
        let finish = {
            container.removeFromSuperview()
            panel?.willMove(toParent: nil)
            panel?.removeFromParent()
        }
        if animated {
            UIView.animate(withDuration: 0.15, delay: 0, options: [.curveEaseOut],
                           animations: { container.alpha = 0 }, completion: { _ in finish() })
        } else {
            finish()
        }
    }

    /// The head folds it; the circle and 44 points around it tick the
    /// reminder; the rest of the row opens its sheet.
    private func tapInFold(_ point: CGPoint, _ fold: Fold) {
        let local = CGPoint(x: point.x - fold.frame.minX, y: point.y - fold.frame.minY)
        guard local.y >= ReminderFoldPanel.rowsTop else {
            closeFold(animated: true)
            return
        }
        let list = ReminderFoldPanel.reminders(in: boxes[fold.dayIndex], ids: fold.ids)
        let row = Int((local.y - ReminderFoldPanel.rowsTop) / ReminderFoldPanel.row)
        guard list.indices.contains(row) else { return }
        if local.x < ReminderFoldPanel.tickZone {
            store.tickReminder?(list[row])
        } else {
            store.openReminder?(list[row])
        }
    }

    /// A reminder done, here or in its sheet: the list gets shorter, and
    /// folds when none is left.
    private func watchFold() {
        guard let fold else { return }
        let box = boxes[fold.dayIndex]
        withObservationTracking {
            _ = box.reminders
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                self?.refreshFold()
                self?.watchFold()
            }
        }
    }

    private func refreshFold() {
        guard let fold, let container = foldView else { return }
        let count = ReminderFoldPanel.reminders(in: boxes[fold.dayIndex], ids: fold.ids).count
        guard count > 0 else {
            closeFold(animated: true)
            return
        }
        let height = ReminderFoldPanel.height(rows: count)
        guard abs(height - fold.frame.height) > 0.5 else { return }
        let frame = CGRect(x: fold.frame.minX, y: fold.frame.minY, width: fold.frame.width, height: height)
        self.fold = Fold(dayIndex: fold.dayIndex, ids: fold.ids, frame: frame)
        UIView.animate(withDuration: 0.2, delay: 0, options: [.curveEaseOut]) { container.frame = frame }
    }

    // MARK: The glow on a circle (build 6D.2)

    @objc private func pressed(_ recognizer: UILongPressGestureRecognizer) {
        guard let gridView = grid?.view else { return }
        let point = recognizer.location(in: gridView)
        switch recognizer.state {
        case .began:
            pressStart = point
            if let circle = circle(at: point, in: gridView) {
                showGlow(at: gridView.convert(circle.center, to: scrollView), size: circle.size)
            }
        case .changed:
            // A finger that moves is scrolling, not ticking.
            if let start = pressStart, hypot(point.x - start.x, point.y - start.y) > 10 { hideGlow() }
        default:
            pressStart = nil
            hideGlow()
        }
    }

    /// The circle under a point that a tap there would tick: in the list,
    /// or in a Day row. 3 Days rows open the sheet, so they get no glow.
    private func circle(at point: CGPoint, in gridView: UIView) -> (center: CGPoint, size: CGFloat)? {
        if let fold {
            guard fold.frame.contains(point) else { return nil }
            let local = CGPoint(x: point.x - fold.frame.minX, y: point.y - fold.frame.minY)
            guard local.y >= ReminderFoldPanel.rowsTop, local.x < ReminderFoldPanel.tickZone else { return nil }
            let row = Int((local.y - ReminderFoldPanel.rowsTop) / ReminderFoldPanel.row)
            let count = ReminderFoldPanel.reminders(in: boxes[fold.dayIndex], ids: fold.ids).count
            guard row < count else { return nil }
            let center = ReminderFoldPanel.circleCenter(row: row)
            return (CGPoint(x: fold.frame.minX + center.x, y: fold.frame.minY + center.y), ReminderFoldPanel.circleSize)
        }
        guard let hit = reminderUnder(point, in: gridView), !hit.compact,
              point.x <= hit.rect.minX + ReminderLook.tickZone else { return nil }
        return (ReminderLook.circleCenter(in: hit.rect), 12)
    }

    private func showGlow(at center: CGPoint, size: CGFloat) {
        let dark = traitCollection.userInterfaceStyle == .dark
        let sage = dark ? UIColor(red: 125 / 255, green: 189 / 255, blue: 175 / 255, alpha: 1)
                        : UIColor(red: 79 / 255, green: 143 / 255, blue: 131 / 255, alpha: 1)
        let diameter = size + 12
        glow.layer.removeAllAnimations()
        glow.transform = .identity
        glow.bounds = CGRect(x: 0, y: 0, width: diameter, height: diameter)
        glow.center = center
        glow.layer.cornerRadius = diameter / 2
        glow.backgroundColor = sage.withAlphaComponent(dark ? 0.3 : 0.2)
        glow.layer.shadowColor = sage.cgColor
        glow.layer.shadowOpacity = dark ? 0.9 : 0.6
        glow.layer.shadowRadius = 7
        glow.layer.shadowOffset = .zero
        scrollView.bringSubviewToFront(glow)
        glow.alpha = 0
        glow.transform = CGAffineTransform(scaleX: 0.7, y: 0.7)
        UIView.animate(withDuration: 0.18, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) {
            self.glow.alpha = 1
            self.glow.transform = .identity
        }
    }

    private func hideGlow() {
        guard glow.alpha > 0 else { return }
        UIView.animate(withDuration: 0.3, delay: 0, options: [.curveEaseOut, .beginFromCurrentState, .allowUserInteraction]) {
            self.glow.alpha = 0
        }
    }

    /// A double tap on empty time: a new plan there, straight in the editor.
    @objc private func doubleTapped(_ recognizer: UITapGestureRecognizer) {
        guard fold == nil, let gridView = grid?.view, let map = hitMap() else { return }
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

    /// The row above the grid, as tall as what it shows and of no height
    /// when there is nothing. Its taps come here, found by the frames the
    /// row reports: SwiftUI buttons don't fire inside the pager.
    private func makeStrip() -> UIView {
        let host = UIHostingController(rootView: PageStrip(
            boxes: boxes, places: store.places, fold: stripFold, hits: stripHits,
            leading: metrics.labelWidth + metrics.gap, fit: stripFit))
        host.safeAreaRegions = []
        host.sizingOptions = [.intrinsicContentSize]
        host.view.backgroundColor = .clear
        host.view.translatesAutoresizingMaskIntoConstraints = false
        host.view.setContentHuggingPriority(.required, for: .vertical)
        host.view.setContentCompressionResistancePriority(.required, for: .vertical)
        addChild(host)
        view.addSubview(host.view)
        host.didMove(toParent: self)
        host.view.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(stripTapped(_:))))
        strip = host.view
        return host.view
    }

    /// A chip opens its event's sheet; "+N" shows every chip of the page.
    @objc private func stripTapped(_ recognizer: UITapGestureRecognizer) {
        guard let strip, let key = stripHits.key(at: recognizer.location(in: strip)) else { return }
        let parts = key.split(separator: "|")
        guard parts.count >= 2, let dayIndex = Int(parts[1]), boxes.indices.contains(dayIndex) else { return }
        let items = boxes[dayIndex].items.filter(\.isAllDay)
        if parts[0] == "more" {
            guard !stripFold.unfolded, items.count > stripFit else { return }
            // "+N" is gone once unfolded; its frame must not catch taps on the
            // wider chips that take its place.
            stripHits.remove(prefix: "more|")
            withAnimation(.easeOut(duration: 0.2)) { stripFold.unfolded = true }
            // The row grows on SwiftUI's next pass; the grid follows smoothly.
            DispatchQueue.main.async { [weak self] in
                UIView.animate(withDuration: 0.2) { self?.view.layoutIfNeeded() }
            }
            return
        }
        guard parts.count == 3, let index = Int(parts[2]), items.indices.contains(index),
              stripFold.unfolded || index < stripFit else { return }
        let item = items[index]
        if item.hasDetails { perform(.showDetails, item) }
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
        // Build 6D.2: no menu while a list is unfolded; a tap folds it first.
        guard fold == nil, let gridView = grid?.view, let map = hitMap(), let view = interaction.view else { return nil }
        let point = view.convert(location, to: gridView)
        // Build 6L: a reminder lies over the events and has its own menu;
        // holding it lifts it, and moving the finger drags it, as a plan.
        if let hit = reminderUnder(point, in: gridView) {
            state.selectedKey = nil
            let reminder = hit.reminder
            let key = ReminderLook.liftPrefix + reminder.id
            return UIContextMenuConfiguration(identifier: key as NSString, previewProvider: nil) { [weak self] _ in
                UIMenu(children: [
                    UIAction(title: "Mark as done", image: UIImage(systemName: "checkmark.circle")) { _ in
                        self?.store.tickReminder?(reminder)
                    },
                    UIAction(title: "Show details", image: UIImage(systemName: "info.circle")) { _ in
                        self?.store.openReminder?(reminder)
                    },
                ])
            }
        }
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
                // Build 6R: "New plan", as on the Mac, where the time had to go.
                UIAction(title: "New plan", image: UIImage(systemName: "plus")) { _ in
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
    /// A reminder being dragged (build 6L), the same way as a plan.
    private struct ReminderDragStart {
        let reminder: ReminderItem
        let dayIndex: Int
        let touchY: CGFloat
    }
    private var reminderDragStart: ReminderDragStart?
    /// The last place shown, for the drop animation: the new start and its day.
    private var dropStart: (start: Date, index: Int)?
    private let tick = UISelectionFeedbackGenerator()

    /// Only plans Holds may move can be dragged: not work meetings, not
    /// plans with guests, not read-only calendars (the same rule as the menu).
    func dragInteraction(_ interaction: UIDragInteraction, itemsForBeginning session: UIDragSession) -> [UIDragItem] {
        guard fold == nil, let gridView = grid?.view, let map = hitMap() else { return [] }
        let point = session.location(in: gridView)
        // Build 6L: a reminder lies over the events and moves like a plan.
        if let hit = reminderUnder(point, in: gridView),
           let index = boxes.firstIndex(where: { $0.reminders.contains { $0.id == hit.reminder.id } }) {
            dragStart = nil
            dropStart = nil
            reminderDragStart = ReminderDragStart(reminder: hit.reminder, dayIndex: index, touchY: point.y)
            let dragItem = UIDragItem(itemProvider: NSItemProvider())
            dragItem.localObject = (ReminderLook.liftPrefix + hit.reminder.id) as NSString
            return [dragItem]
        }
        reminderDragStart = nil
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
        parameters.visiblePath = UIBezierPath(roundedRect: lift.view.bounds, cornerRadius: cornerRadius(forKey: id as String))
        return UITargetedDragPreview(view: lift.view, parameters: parameters,
                                     target: UIDragPreviewTarget(container: lift.container, center: lift.center))
    }

    /// Plans never leave Holds.
    func dragInteraction(_ interaction: UIDragInteraction,
                         sessionIsRestrictedToDraggingApplication session: UIDragSession) -> Bool {
        true
    }

    func dragInteraction(_ interaction: UIDragInteraction, sessionWillBegin session: UIDragSession) {
        if let start = reminderDragStart {
            state.liftedKey = nil
            state.selectedKey = nil
            state.reminderDrag = MyDayState.ReminderDrag(id: start.reminder.id, newDue: start.reminder.due)
            tick.prepare()
            return
        }
        guard let start = dragStart else { return }
        state.liftedKey = nil
        state.selectedKey = start.key
        state.dragMove = MyDayState.DragMove(key: start.key, info: start.info, newStart: start.info.occurrenceStart)
        tick.prepare()
    }

    func dragInteraction(_ interaction: UIDragInteraction, session: UIDragSession,
                         didEndWith operation: UIDropOperation) {
        dragStart = nil
        reminderDragStart = nil
        state.dragMove = nil
        state.reminderDrag = nil
    }

    func dropInteraction(_ interaction: UIDropInteraction, canHandle session: UIDropSession) -> Bool {
        session.localDragSession != nil && (dragStart != nil || reminderDragStart != nil)
    }

    func dropInteraction(_ interaction: UIDropInteraction, sessionDidUpdate session: UIDropSession) -> UIDropProposal {
        if let start = reminderDragStart, let gridView = grid?.view {
            let drag = MyDayState.ReminderDrag(id: start.reminder.id,
                                               newDue: reminderTarget(session.location(in: gridView), start).start)
            if state.reminderDrag != drag {
                if state.reminderDrag != nil { tick.selectionChanged() }
                state.reminderDrag = drag
            }
            return UIDropProposal(operation: .move)
        }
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
        if let start = reminderDragStart {
            state.reminderDrag = MyDayState.ReminderDrag(id: start.reminder.id, newDue: start.reminder.due)
            return
        }
        guard let start = dragStart else { return }
        state.dragMove = MyDayState.DragMove(key: start.key, info: start.info, newStart: start.info.occurrenceStart)
    }

    /// The drop goes the way of "Move 15 minutes later": the question for a
    /// repeating plan, then the 10-second undo ring. Nothing is written here.
    func dropInteraction(_ interaction: UIDropInteraction, performDrop session: UIDropSession) {
        // A reminder: the same 10-second undo ring as a plan (6L).
        if let start = reminderDragStart, let gridView = grid?.view {
            let target = reminderTarget(session.location(in: gridView), start)
            dropStart = target
            state.reminderDrag = nil
            guard abs(target.start.timeIntervalSince(start.reminder.due)) >= 60 else { return }
            store.moveReminder?(start.reminder, target.start)
            return
        }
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
        if let start = reminderDragStart, let gridView = grid?.view {
            let due = dropStart?.start ?? start.reminder.due
            let index = dropStart?.index ?? start.dayIndex
            let width = metrics.dayWidth(total: gridView.bounds.width, days: boxes.count)
            let rect = ReminderLook.rect(due: due, dayStart: boxes[index].day, dayIndex: index, dayWidth: width,
                                         metrics: metrics)
            return defaultPreview.retargetedPreview(
                with: UIDragPreviewTarget(container: gridView, center: CGPoint(x: rect.midX, y: rect.midY)))
        }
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

    /// A reminder's new time under the finger, the way `dragTarget` finds a
    /// plan's: whole quarter hours from where the drag began, inside the day
    /// under the finger, at the latest 23:45 (6L).
    private func reminderTarget(_ point: CGPoint, _ start: ReminderDragStart) -> (start: Date, index: Int) {
        let index = dayIndex(atX: point.x)
        let due = start.reminder.due
        let base = Calendar.current.date(byAdding: .day, value: index - start.dayIndex, to: due) ?? due
        let shift = metrics.clamp(minutes: metrics.snappedMinutes(forDistance: point.y - start.touchY),
                                  start: base, end: base.addingTimeInterval(15 * 60),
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
        guard let gridView = grid?.view, let frame = frame(forKey: id) else { return nil }
        let picture = gridView.resizableSnapshotView(from: frame, afterScreenUpdates: false, withCapInsets: .zero)
            ?? UIView(frame: CGRect(origin: .zero, size: frame.size))
        return (picture, gridView, CGPoint(x: frame.midX, y: frame.midY))
    }

    /// An event's frame by its grid id, or a reminder's row (6L).
    private func frame(forKey key: String) -> CGRect? {
        if key.hasPrefix(ReminderLook.liftPrefix) {
            return reminderFrame(String(key.dropFirst(ReminderLook.liftPrefix.count)))
        }
        return hitMap()?.frames.first(where: { $0.id == key })?.rect
    }

    private func cornerRadius(forKey key: String) -> CGFloat {
        key.hasPrefix(ReminderLook.liftPrefix) ? 7 : style.cornerRadius
    }

    /// A reminder's row on this page, by its id.
    private func reminderFrame(_ id: String) -> CGRect? {
        guard let gridView = grid?.view else { return nil }
        let width = metrics.dayWidth(total: gridView.bounds.width, days: boxes.count)
        for (index, box) in boxes.enumerated() {
            let rows = ReminderLook.layout(box.reminders, dayStart: box.day, dayIndex: index, dayWidth: width,
                                           metrics: metrics, events: box.entries).rows
            if let row = rows.first(where: { $0.reminder.id == id }) { return row.rect }
        }
        return nil
    }

    /// The event alone lifts, not the whole page: a picture of its frame.
    /// On empty time, the new plan lifts as a dashed hour.
    private func preview(for identifier: any NSCopying) -> UITargetedPreview? {
        guard let id = identifier as? NSString, let gridView = grid?.view else { return nil }
        if let plan = newPlanFrame(id as String) {
            // Drawn to a picture first: a SwiftUI view outside the window came
            // out empty in the preview, with only a dashed line (build V1).
            let isDark = gridView.traitCollection.userInterfaceStyle == .dark
            let renderer = ImageRenderer(content: NewPlanBox(start: plan.start, style: style)
                .frame(width: plan.rect.width, height: plan.rect.height)
                // Build 6D: the renderer has no appearance of its own.
                .environment(\.colorScheme, isDark ? .dark : .light))
            renderer.scale = gridView.traitCollection.displayScale
            let picture = newPlanPreview ?? UIImageView()
            picture.image = renderer.uiImage
            picture.frame = CGRect(origin: .zero, size: plan.rect.size)
            newPlanPreview = picture
            let parameters = UIPreviewParameters()
            // The mockup's dark base under the dashed outline (#24282B); in
            // light, the light background's grey (build 6D).
            parameters.backgroundColor = isDark
                ? UIColor(red: 36 / 255, green: 40 / 255, blue: 43 / 255, alpha: 1)
                : UIColor(red: 240 / 255, green: 241 / 255, blue: 244 / 255, alpha: 1)
            parameters.visiblePath = UIBezierPath(roundedRect: picture.bounds, cornerRadius: style.cornerRadius)
            let target = UIPreviewTarget(container: gridView, center: CGPoint(x: plan.rect.midX, y: plan.rect.midY))
            return UITargetedPreview(view: picture, parameters: parameters, target: target)
        }
        guard let frame = frame(forKey: id as String) else { return nil }
        let picture = gridView.resizableSnapshotView(from: frame, afterScreenUpdates: false, withCapInsets: .zero)
            ?? UIView(frame: CGRect(origin: .zero, size: frame.size))
        let parameters = UIPreviewParameters()
        parameters.backgroundColor = .clear
        parameters.visiblePath = UIBezierPath(roundedRect: CGRect(origin: .zero, size: frame.size),
                                              cornerRadius: cornerRadius(forKey: id as String))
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
                    // Build 1.0.1: every column carries the line; it shows only
                    // while its day is today, checked each minute.
                    PhoneNowLine(dayStart: box.day, hourHeight: metrics.hourHeight,
                                 x: gridX + CGFloat(index) * width, width: width)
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
            ForEach(box.sharedEntries(metrics)) { entry in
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
            // Side by side when they share a time (build 6D.1).
            let placed = ReminderLook.layout(box.reminders, dayStart: box.day, dayIndex: index,
                                             dayWidth: dayWidth, metrics: metrics, events: box.entries)
            ForEach(placed.more) { more in
                ReminderMoreChip(text: more.text, compact: ReminderLook.isCompact(dayWidth: more.rect.width))
                    .frame(width: more.rect.width, height: more.rect.height)
                    .offset(x: more.rect.minX, y: more.rect.minY)
            }
            let reminderDrag = state.reminderDrag
            ForEach(placed.rows, id: \.reminder.id) { row in
                ReminderChip(reminder: row.reminder, compact: ReminderLook.isCompact(dayWidth: row.rect.width),
                             done: ticks.isOn(row.reminder.id))
                    .frame(width: row.rect.width, height: row.rect.height)
                    .opacity(reminderOpacity(row.reminder, lifted: lifted, drag: reminderDrag))
                    .offset(x: row.rect.minX, y: row.rect.minY)
            }
            // Build 6L: the reminder under the finger, at its new time.
            if let reminderDrag, let moving = movingReminder(reminderDrag) {
                let rect = ReminderLook.rect(due: reminderDrag.newDue, dayStart: box.day, dayIndex: index,
                                             dayWidth: dayWidth, metrics: metrics)
                ReminderChip(reminder: moving, compact: ReminderLook.isCompact(dayWidth: rect.width), done: false)
                    .frame(width: rect.width, height: rect.height)
                    .overlay {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(Tone.sage, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    }
                    .offset(x: rect.minX, y: rect.minY)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// Hidden while lifted by the menu; faded while dragged away (6L).
    private func reminderOpacity(_ reminder: ReminderItem, lifted: String?,
                                 drag: MyDayState.ReminderDrag?) -> Double {
        if lifted == ReminderLook.liftPrefix + reminder.id { return 0 }
        if let drag, drag.id == reminder.id, drag.newDue != reminder.due { return 0.35 }
        return 1
    }

    /// The dragged reminder at its new time, when that falls on this day.
    private func movingReminder(_ drag: MyDayState.ReminderDrag) -> ReminderItem? {
        let dayEnd = Calendar.current.date(byAdding: .day, value: 1, to: box.day) ?? box.day.addingTimeInterval(86_400)
        guard drag.newDue >= box.day, drag.newDue < dayEnd,
              let reminder = pageBoxes.flatMap(\.reminders).first(where: { $0.id == drag.id }),
              reminder.due != drag.newDue
        else { return nil }
        return reminder.moved(to: drag.newDue)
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
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let tint = HoldsPalette.hold(scheme)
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
            if let hours = NowPosition.hours(in: dayStart, now: context.date) {
                let y = CGFloat(hours) * hourHeight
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
                        .foregroundStyle(Ink.secondary)
                    Text(day.formatted(.dateTime.day()))
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(isToday ? Color.white : Ink.primary)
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

/// Above the grid of one page: where the person works each day, then the
/// day's all-day events in a row, those that don't fit as "+N" (mockup
/// S10nStripViews, variant B). Nothing to show, nothing drawn. The page
/// handles the taps, by the frames this row reports to `hits`.
struct PageStrip: View {
    static let space = "holdsPageStrip"
    private static let line: CGFloat = 20

    let boxes: [DayBox]
    let places: PlaceBook
    let fold: StripFold
    let hits: StripHits
    /// The width of the hour labels: the first day starts there.
    let leading: CGFloat
    let fit: Int

    var body: some View {
        let allDay = boxes.map { $0.items.filter(\.isAllDay) }
        let dayPlaces = boxes.map { places.on($0.day) }
        let hasPlaces = dayPlaces.contains { !$0.isEmpty }
        let hasAllDay = allDay.contains { !$0.isEmpty }
        if hasPlaces || hasAllDay {
            HStack(alignment: .top, spacing: 0) {
                VStack(alignment: .trailing, spacing: 4) {
                    if hasPlaces { Color.clear.frame(height: Self.line) }
                    if hasAllDay {
                        Text("all-day")
                            .font(.system(size: 11))
                            .foregroundStyle(Ink.secondary)
                            .frame(height: Self.line)
                    }
                }
                .frame(width: max(leading - 6, 0), alignment: .trailing)
                .padding(.trailing, 6)
                ForEach(Array(boxes.enumerated()), id: \.element.day) { index, box in
                    VStack(alignment: .leading, spacing: 4) {
                        if hasPlaces {
                            PlaceLine(places: dayPlaces[index], day: box.day,
                                      iconsOnly: boxes.count > 1 && dayPlaces[index].count > 1, size: 12.5)
                                .frame(height: Self.line, alignment: .leading)
                        }
                        if hasAllDay {
                            chips(allDay[index], day: index)
                        }
                    }
                    .padding(.leading, 4)
                    .padding(.trailing, boxes.count > 1 ? 4 : 0)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.bottom, 6)
            .coordinateSpace(.named(Self.space))
        }
    }

    @ViewBuilder
    private func chips(_ items: [DayItem], day: Int) -> some View {
        if fold.unfolded {
            VStack(alignment: .leading, spacing: 3) {
                ForEach(items.indices, id: \.self) { index in
                    chip(items[index], key: "chip|\(day)|\(index)")
                }
            }
        } else {
            let shown = min(items.count, fit)
            HStack(spacing: 4) {
                ForEach(0..<shown, id: \.self) { index in
                    chip(items[index], key: "chip|\(day)|\(index)")
                }
                if items.count > shown {
                    MoreChip(count: items.count - shown, size: 12)
                        .stripHit("more|\(day)", in: hits)
                }
            }
            .frame(height: Self.line)
        }
    }

    private func chip(_ item: DayItem, key: String) -> some View {
        AllDayChip(item: item, size: 12)
            .stripHit(key, in: hits)
            .accessibilityAddTraits(.isButton)
    }
}

/// "+N" was tapped on this page: every all-day chip shows, in a column.
@Observable
final class StripFold {
    var unfolded = false
}

/// Where each chip and "+N" of a page's row stands. Written as they are
/// laid out, read only on a tap: nothing draws from it.
final class StripHits {
    private var frames: [String: CGRect] = [:]

    func set(_ frame: CGRect, for key: String) {
        frames[key] = frame
    }

    func remove(prefix: String) {
        frames = frames.filter { !$0.key.hasPrefix(prefix) }
    }

    /// The chip under the finger, else the nearest within a few points: a
    /// finger is wider than a chip is tall.
    func key(at point: CGPoint) -> String? {
        if let exact = frames.first(where: { $0.value.contains(point) }) { return exact.key }
        let near = frames.filter { $0.value.insetBy(dx: -4, dy: -8).contains(point) }
        return near.min { distance($0.value, point) < distance($1.value, point) }?.key
    }

    private func distance(_ rect: CGRect, _ point: CGPoint) -> CGFloat {
        hypot(rect.midX - point.x, rect.midY - point.y)
    }
}

private extension View {
    func stripHit(_ key: String, in hits: StripHits) -> some View {
        background(
            GeometryReader { geometry in
                Color.clear.onChange(of: geometry.frame(in: .named(PageStrip.space)), initial: true) { _, frame in
                    hits.set(frame, for: key)
                }
            }
        )
    }
}
