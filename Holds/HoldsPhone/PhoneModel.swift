import CalendarBridge
import EventKit
import Foundation
import Observation
import SyncCore
import UIKit

struct PhoneCalendar: Identifiable, Hashable {
    let id: String
    let title: String
    let account: String
    let isWritable: Bool
}

/// A personal plan and the time its block will take, for the preview step.
struct PreviewPair: Identifiable {
    let id = UUID()
    let title: String
    let interval: Interval
}

enum OnboardingStep {
    case promise, work, personal, preview, done
}

/// The iPhone's own model, written apart from the Mac's AppModel and
/// following the same logic: the choices live in UserDefaults, and any
/// change rebuilds one SyncEngine from them.
@Observable
@MainActor
final class PhoneModel {

    /// Until stage 6 the iPhone writes only here, apart from the Mac's
    /// "Holds Test": the two devices give one calendar different ids.
    /// Any other target runs as a dry run.
    static let testCalendarTitle = "Holds Test iPhone"
    static let daysAhead = 30
    static let titleChoices = ["Busy 🔒", "Busy", "Занят", "Personal"]

    private(set) var access: CalendarAccess = CalendarBridge.access
    private(set) var calendars: [PhoneCalendar] = []
    private(set) var targetID: String?
    private(set) var sourceIDs: Set<String>
    private(set) var blockTitle: String
    private(set) var skipAllDay: Bool
    private(set) var skipFree: Bool
    private(set) var skipDeclined: Bool
    private(set) var isOnboarded: Bool
    private(set) var isPaused: Bool
    private(set) var engine: SyncEngine?
    /// A one-line outcome to show, such as the result of Remove all blocks.
    private(set) var message: String?

    var step: OnboardingStep = .promise
    /// The block name while it is being typed; saved by `commitTitle`.
    var titleDraft: String
    /// Upcoming plans that get a block, the first few shown as pairs.
    private(set) var previewPairs: [PreviewPair] = []
    /// All upcoming plans that get a block, with or without one already.
    private(set) var previewCount = 0
    /// Blocks that adding will create; the rest are in place already.
    private(set) var previewNewCount = 0
    private(set) var addedCount = 0
    private(set) var isAdding = false
    /// Set while the Remove all blocks question is on screen.
    private(set) var removeCount: Int?

    @ObservationIgnored private let bridge = CalendarBridge()
    @ObservationIgnored private let defaults = UserDefaults.standard
    @ObservationIgnored private var storeObserver: NSObjectProtocol?
    /// The engine runs only after the person agreed to add blocks.
    @ObservationIgnored private var engineEnabled: Bool

    private enum Keys {
        static let sources = "sourceCalendarIDs"
        static let target = "targetCalendarID"
        static let title = "blockTitle"
        static let skipAllDay = "skipAllDay"
        static let skipFree = "skipFree"
        static let skipDeclined = "skipDeclined"
        static let onboarded = "onboarded"
        static let paused = "paused"
    }

    init() {
        let defaults = UserDefaults.standard
        let title = defaults.string(forKey: Keys.title) ?? "Busy 🔒"
        let onboarded = defaults.bool(forKey: Keys.onboarded)
        sourceIDs = Set(defaults.stringArray(forKey: Keys.sources) ?? [])
        targetID = defaults.string(forKey: Keys.target)
        blockTitle = title
        titleDraft = title
        skipAllDay = defaults.object(forKey: Keys.skipAllDay) as? Bool ?? true
        skipFree = defaults.object(forKey: Keys.skipFree) as? Bool ?? true
        skipDeclined = defaults.object(forKey: Keys.skipDeclined) as? Bool ?? true
        isOnboarded = onboarded
        isPaused = defaults.bool(forKey: Keys.paused)
        engineEnabled = onboarded
        refresh()
    }

    // MARK: Access

    /// Asks only from a button: the system shows its prompt once.
    func requestAccess() async {
        if access != .full {
            access = await bridge.requestFullAccess()
        }
        refresh()
    }

    /// Launch and every return to the front: access may have changed in
    /// Settings, and coming back is a good moment to sync.
    func becameActive() {
        refresh()
        if engine == nil {
            restartEngine()
        } else {
            engine?.syncNow()
        }
    }

    func refresh() {
        access = CalendarBridge.access
        guard access == .full else {
            calendars = []
            stopEngine()
            return
        }
        observeStore()
        reloadCalendars()
    }

    func openSettingsApp() {
        if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
    }

    private func observeStore() {
        guard storeObserver == nil else { return }
        storeObserver = NotificationCenter.default.addObserver(
            forName: .EKEventStoreChanged, object: bridge.store, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.reloadCalendars() }
        }
    }

    private func reloadCalendars() {
        calendars = bridge.calendars().map {
            PhoneCalendar(
                id: $0.calendarIdentifier,
                title: $0.title,
                account: $0.source.title,
                isWritable: $0.allowsContentModifications
            )
        }
    }

    // MARK: Calendars

    var targetCalendar: PhoneCalendar? {
        calendars.first { $0.id == targetID }
    }

    var isTestTarget: Bool {
        targetCalendar?.title == Self.testCalendarTitle
    }

    /// Blocks can go only into a calendar Holds may write to.
    var targetChoices: [PhoneCalendar] {
        calendars.filter(\.isWritable)
    }

    /// The target is left out, so it can never be copied onto itself.
    var sourceChoices: [PhoneCalendar] {
        calendars.filter { $0.id != targetID }
    }

    /// Selected personal calendars that exist on this iPhone right now.
    var activeSourceIDs: [String] {
        calendars.map(\.id).filter { sourceIDs.contains($0) && $0 != targetID }
    }

    var isConfigured: Bool {
        access == .full && targetCalendar != nil && !activeSourceIDs.isEmpty
    }

    // MARK: Choices, shared by onboarding and Settings

    func setTarget(_ id: String) {
        targetID = id
        sourceIDs.remove(id)
        save()
        restartEngine()
    }

    /// While testing, the work calendar step starts on the test calendar.
    func preselectTestTarget() {
        guard targetID == nil, let test = calendars.first(where: { $0.title == Self.testCalendarTitle }) else { return }
        setTarget(test.id)
    }

    func toggleSource(_ id: String) {
        if sourceIDs.contains(id) {
            sourceIDs.remove(id)
        } else {
            sourceIDs.insert(id)
        }
        save()
        restartEngine()
    }

    func setSkip(allDay: Bool? = nil, free: Bool? = nil, declined: Bool? = nil) {
        if let allDay { skipAllDay = allDay }
        if let free { skipFree = free }
        if let declined { skipDeclined = declined }
        save()
        restartEngine()
    }

    /// An empty name keeps the old one.
    func commitTitle() {
        let trimmed = titleDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            titleDraft = blockTitle
            return
        }
        guard trimmed != blockTitle else { return }
        blockTitle = trimmed
        titleDraft = trimmed
        save()
        restartEngine()
    }

    func setPaused(_ paused: Bool) {
        isPaused = paused
        defaults.set(paused, forKey: Keys.paused)
        engine?.setPaused(paused)
    }

    func syncNow() {
        message = nil
        engine?.syncNow()
    }

    private func save() {
        defaults.set(Array(sourceIDs), forKey: Keys.sources)
        defaults.set(targetID, forKey: Keys.target)
        defaults.set(blockTitle, forKey: Keys.title)
        defaults.set(skipAllDay, forKey: Keys.skipAllDay)
        defaults.set(skipFree, forKey: Keys.skipFree)
        defaults.set(skipDeclined, forKey: Keys.skipDeclined)
    }

    // MARK: Onboarding

    /// Reads the next 30 days without writing anything: every upcoming plan
    /// that gets a block (shown as pairs, whether its block exists yet or
    /// not), and how many blocks adding will create.
    func preparePreview() {
        guard isConfigured, let targetID else {
            previewPairs = []
            previewCount = 0
            previewNewCount = 0
            return
        }
        let now = Date()
        let end = now.addingTimeInterval(Double(Self.daysAhead) * 86_400)
        do {
            let snapshot = try bridge.snapshot(sourceIDs: activeSourceIDs, targetID: targetID, from: now, to: end)
            let window = settings(from: now, to: end)
            // DayModel marks each personal plan blocked, pending or skipped by a rule.
            let plans = DayModel.items(sources: snapshot.sources, target: snapshot.target, settings: window, from: now, to: end)
                .filter { $0.kind == .personal(.blocked) || $0.kind == .personal(.pending) }
            previewCount = plans.count
            previewPairs = plans.prefix(3).map {
                PreviewPair(title: $0.title.isEmpty ? "(No title)" : $0.title, interval: $0.interval)
            }
            previewNewCount = SyncPlanner.plan(sources: snapshot.sources, target: snapshot.target, settings: window).create.count
            message = nil
        } catch {
            previewPairs = []
            previewCount = 0
            previewNewCount = 0
            message = "\(error)"
        }
    }

    /// "Add blocks": the first moment Holds writes. Runs one pass to the end,
    /// then counts what is in the target calendar.
    func addBlocks() async {
        commitTitle()
        isAdding = true
        let end = Date().addingTimeInterval(Double(Self.daysAhead) * 86_400)
        let before = targetID.flatMap { try? bridge.countBlocks(targetID: $0, from: Date(), to: end) } ?? 0
        engineEnabled = true
        restartEngine()
        if let engine {
            await engine.runOnce(.start, deferDeletes: false)
        }
        if isTestTarget, let targetID {
            let after = (try? bridge.countBlocks(targetID: targetID, from: Date(), to: end)) ?? before
            addedCount = max(after - before, 0)
        } else {
            addedCount = 0
        }
        isAdding = false
        step = .done
    }

    func finishOnboarding() {
        isOnboarded = true
        defaults.set(true, forKey: Keys.onboarded)
    }

    private func settings(from: Date, to: Date) -> SyncSettings {
        SyncSettings(
            blockTitle: blockTitle,
            visibleSourceIDs: Set(activeSourceIDs),
            windowStart: from,
            windowEnd: to,
            skipAllDay: skipAllDay,
            skipFree: skipFree,
            skipDeclined: skipDeclined
        )
    }

    // MARK: Remove all blocks

    /// Past blocks go too, so nothing of Holds is left behind.
    private var removeRange: (from: Date, to: Date) {
        (Date().addingTimeInterval(-30 * 86_400), Date().addingTimeInterval(400 * 86_400))
    }

    /// Counts the blocks first, for the question. Only for the test
    /// calendar until stage 7.
    func prepareRemoveAll() {
        guard isTestTarget, let targetID else { return }
        let range = removeRange
        removeCount = (try? bridge.countBlocks(targetID: targetID, from: range.from, to: range.to)) ?? 0
    }

    func cancelRemoveAll() {
        removeCount = nil
    }

    /// Pauses first: a running engine would put the blocks straight back.
    func removeAll() {
        removeCount = nil
        guard isTestTarget, let targetID else { return }
        setPaused(true)
        let range = removeRange
        do {
            let removed = try bridge.removeAllBlocks(targetID: targetID, from: range.from, to: range.to)
            message = "Removed \(removed) block\(removed == 1 ? "" : "s"). Holds is paused, so it won't add them back until you resume."
        } catch {
            message = "Couldn't remove blocks: \(error)"
        }
    }

    // MARK: Engine

    private func restartEngine() {
        stopEngine()
        guard engineEnabled, isConfigured, let targetID else { return }
        let config = EngineConfig(
            sourceIDs: activeSourceIDs,
            visibleSourceIDs: calendars.map(\.id).filter { $0 != targetID },
            targetID: targetID,
            blockTitle: blockTitle,
            days: Self.daysAhead,
            skipAllDay: skipAllDay,
            skipFree: skipFree,
            skipDeclined: skipDeclined,
            writes: isTestTarget,
            schedulerIdentifier: "de.ahodge.holds.phone.sync"
        )
        let newEngine = SyncEngine(bridge: bridge, config: config)
        newEngine.start()
        if isPaused { newEngine.setPaused(true) }
        engine = newEngine
    }

    private func stopEngine() {
        engine?.stop()
        engine = nil
    }
}
