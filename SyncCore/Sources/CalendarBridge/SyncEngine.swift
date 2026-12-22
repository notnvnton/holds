import EventKit
import Foundation
import Observation
import SyncCore
#if os(macOS)
import AppKit
#endif

public struct EngineConfig: Sendable {
    /// Personal calendars whose events get blocks.
    public var sourceIDs: [String]
    /// Calendar id to the key of its source, written into the markers (build 6V).
    public var sourceKeys: [String: String]
    /// Sources the person removed: their blocks go at once (build 6V.2).
    public var removedSourceIDs: [String]
    /// Every calendar this device can read right now, selected or not. Blocks
    /// from a calendar in this list but not in `sourceIDs` are removed, so
    /// unticking a calendar clears its blocks. Blocks from a calendar missing
    /// from this list are kept, because this device cannot see it.
    /// Nil means the same as `sourceIDs`.
    public var visibleSourceIDs: [String]?
    public var targetID: String
    public var blockTitle: String
    /// How far ahead blocks are kept, in days.
    public var days: Int
    /// How often to ask for fresh data from other devices. The app offers 5, 15, 30 or 60 minutes.
    public var timerMinutes: Int
    /// Calendar changes often come in bursts. Wait this long after the last one.
    public var debounceSeconds: Double
    /// Pause between the two reads that must agree before a block is deleted.
    public var confirmDelaySeconds: Double
    /// After the Mac wakes, the network needs a moment.
    public var wakeDelaySeconds: Double
    /// Skip rules from settings: these events get no block.
    public var skipAllDay: Bool
    public var skipFree: Bool
    public var skipDeclined: Bool
    /// False: plan and log only, never write.
    public var writes: Bool
    /// Blocks go straight into the signed-in account when it shows the same
    /// work calendar. False: the account's plan is only logged.
    public var remoteWrites: Bool
    /// This device has no copy of the work calendar: every pass goes through
    /// the signed-in account or does not happen. `targetID` is then only a
    /// name for what the engine remembers, never a calendar on this device.
    public var onlyRemote: Bool
    public var schedulerIdentifier: String

    public init(
        sourceIDs: [String],
        sourceKeys: [String: String] = [:],
        removedSourceIDs: [String] = [],
        visibleSourceIDs: [String]? = nil,
        targetID: String,
        blockTitle: String = "Busy 🔒",
        days: Int = 14,
        timerMinutes: Int = 5,
        debounceSeconds: Double = 3,
        confirmDelaySeconds: Double = 20,
        wakeDelaySeconds: Double = 10,
        skipAllDay: Bool = true,
        skipFree: Bool = true,
        skipDeclined: Bool = true,
        writes: Bool,
        remoteWrites: Bool = false,
        onlyRemote: Bool = false,
        schedulerIdentifier: String = "de.ahodge.holds.sync"
    ) {
        self.sourceIDs = sourceIDs
        self.sourceKeys = sourceKeys
        self.removedSourceIDs = removedSourceIDs
        self.visibleSourceIDs = visibleSourceIDs
        self.targetID = targetID
        self.blockTitle = blockTitle
        self.days = days
        self.timerMinutes = timerMinutes
        self.debounceSeconds = debounceSeconds
        self.confirmDelaySeconds = confirmDelaySeconds
        self.wakeDelaySeconds = wakeDelaySeconds
        self.skipAllDay = skipAllDay
        self.skipFree = skipFree
        self.skipDeclined = skipDeclined
        self.writes = writes
        self.remoteWrites = remoteWrites
        self.onlyRemote = onlyRemote
        self.schedulerIdentifier = schedulerIdentifier
    }
}

public enum PassReason: String, Sendable {
    case start, change, timer, wake, manual, followUp = "follow-up", background
}

/// What the last pass changed (stage 5, build 5F2), so "Sync Holds" can say
/// it aloud. Two writes in one pass (the immediate part, then the confirmed
/// deletions) add up.
public struct PassChanges: Sendable, Equatable {
    public var created = 0
    public var deleted = 0
    public var renamed = 0
    /// Deletions a deferred pass left for the next one.
    public var waiting = 0

    public init() {}

    public var isEmpty: Bool {
        created == 0 && deleted == 0 && renamed == 0
    }
}

public struct EngineLogEntry: Identifiable, Sendable {
    public let id = UUID()
    public let date: Date
    public let text: String
}

/// Decides when a sync pass runs and carries it out. What a pass changes is
/// decided by SyncCore; this class only handles timing and safety around it.
///
/// A pass runs on: start, a calendar change (after a short pause), the
/// safety-net timer, waking from sleep, and Sync now.
@Observable
@MainActor
public final class SyncEngine {

    public private(set) var isRunning = false
    public private(set) var isPassing = false
    public private(set) var isPaused = false
    public private(set) var lastPassAt: Date?
    public private(set) var lastError: String?
    /// Set when a pass wanted to delete many blocks at once and stopped.
    public private(set) var heldBackDeletes: Int?
    public private(set) var log: [EngineLogEntry] = []
    /// Set fresh by every pass (build 5F2).
    public private(set) var lastChanges = PassChanges()
    /// Marker codes of deletions a deferred pass wanted but could not confirm
    /// (see `runOnce`). The next deferred pass confirms against them. The app
    /// saves them between launches and sets them back after start.
    public var waitingDeleteNonces: Set<String> = []

    @ObservationIgnored public var onLog: ((EngineLogEntry) -> Void)?
    /// The work calendar through a signed-in account. nil: the device's
    /// calendar only. The engine plans the same way for both.
    @ObservationIgnored public weak var remote: (any WorkCalendarRemote)?
    /// Blocks the account has after the last pass through it, so the day
    /// view shows a plan as blocked before the device's calendar catches up.
    @ObservationIgnored public var onRemoteBlocks: ((Set<Interval>) -> Void)?
    @ObservationIgnored private var remoteBlocks: Set<Interval> = []
    @ObservationIgnored private var flicker = FlickerGuard()
    /// How long a device pass adds no blocks after a write through the
    /// account: the Mac fetches the work calendar from Google every 15 minutes.
    static let deviceWaitAfterRemote: TimeInterval = 15 * 60
    /// Build 1.0.1 (6S): marker codes of blocks already given the silent
    /// alarm. Kept between launches (review 2026-12-02, 2): a block that comes
    /// back loud is never written again, so two devices can't rewrite each
    /// other's blocks in a loop. Only codes still in the calendar are kept.
    @ObservationIgnored private var silencedNonces: Set<String> = []
    /// True once a block in this work calendar was seen ringing: from then on
    /// new and renamed blocks are written silent. Kept between launches.
    @ObservationIgnored private var silentTarget = false
    @ObservationIgnored private let defaults: UserDefaults
    /// How many such blocks the log last mentioned, so the line is not repeated every pass.
    @ObservationIgnored private var lastStubborn = 0
    @ObservationIgnored public let config: EngineConfig
    @ObservationIgnored private let bridge: CalendarBridge
    @ObservationIgnored private var storeObserver: NSObjectProtocol?
    @ObservationIgnored private var wakeObserver: NSObjectProtocol?
    @ObservationIgnored private var waitingTask: Task<Void, Never>?
    @ObservationIgnored private var waitingReason: PassReason?
    @ObservationIgnored private var queuedReason: PassReason?
    #if os(macOS)
    @ObservationIgnored private var scheduler: NSBackgroundActivityScheduler?
    #endif

    public init(bridge: CalendarBridge, config: EngineConfig, defaults: UserDefaults = .standard) {
        self.bridge = bridge
        self.config = config
        self.defaults = defaults
        silentTarget = defaults.bool(forKey: Self.silentKey(config.targetID))
        silencedNonces = Set(defaults.stringArray(forKey: Self.silencedKey(config.targetID)) ?? [])
    }

    static func silentKey(_ targetID: String) -> String { "holds.silentBlocks.\(targetID)" }
    static func silencedKey(_ targetID: String) -> String { "holds.silencedBlocks.\(targetID)" }
    /// When this device last wrote blocks through the account. Kept between
    /// launches, so a restart right after a write does not add a second block.
    static func remoteWroteKey(_ targetID: String) -> String { "holds.remoteWroteAt.\(targetID)" }

    // MARK: Control

    public func start() {
        guard !isRunning else { return }
        isRunning = true

        storeObserver = NotificationCenter.default.addObserver(
            forName: .EKEventStoreChanged, object: bridge.store, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.calendarsChanged() }
        }

        #if os(macOS)
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.request(.wake, after: self.config.wakeDelaySeconds)
            }
        }
        startTimer()
        #endif

        note("Started: \(config.sourceIDs.count) personal calendar(s), timer \(config.timerMinutes) min, \(config.writes ? "writing" : "dry run")")
        request(.start, after: 0)
    }

    public func stop() {
        guard isRunning else { return }
        isRunning = false
        if let storeObserver { NotificationCenter.default.removeObserver(storeObserver) }
        #if os(macOS)
        if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
        scheduler?.invalidate()
        scheduler = nil
        #endif
        storeObserver = nil
        wakeObserver = nil
        waitingTask?.cancel()
        waitingTask = nil
        note("Stopped")
    }

    public func setPaused(_ paused: Bool) {
        guard paused != isPaused else { return }
        isPaused = paused
        note(paused ? "Paused" : "Resumed")
        if !paused { request(.manual, after: 0) }
    }

    public func syncNow() {
        request(.manual, after: 0)
    }

    /// One pass from start to finish, for a background launch now and a
    /// Shortcut later. Returns when the pass is done. A waiting pass is
    /// replaced by this one; a running pass is waited out first.
    ///
    /// With `deferDeletes` the pass does not read twice: iOS gives a
    /// background launch about 30 seconds, too little for the 20-second
    /// pause. New blocks go in at once; a plain deletion is only remembered
    /// in `waitingDeleteNonces` and happens in the next deferred pass that
    /// still wants it.
    public func runOnce(_ reason: PassReason = .background, deferDeletes: Bool = true) async {
        guard isRunning else { return }
        waitingTask?.cancel()
        waitingTask = nil
        waitingReason = nil
        while isPassing {
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
        // A paused engine skips the pass; then nothing from an older pass is reported.
        lastChanges = PassChanges()
        await pass(reason, deferDeletes: deferDeletes)
    }

    // MARK: Triggers

    private func calendarsChanged() {
        request(.change, after: config.debounceSeconds)
    }

    #if os(macOS)
    private func startTimer() {
        let timer = NSBackgroundActivityScheduler(identifier: config.schedulerIdentifier)
        timer.repeats = true
        timer.interval = TimeInterval(config.timerMinutes * 60)
        timer.tolerance = timer.interval / 4
        timer.qualityOfService = .utility
        timer.schedule { [weak self] completion in
            Task { @MainActor in
                self?.request(.timer, after: 0)
                completion(.finished)
            }
        }
        scheduler = timer
    }
    #endif

    /// Asks for a pass. Requests that come close together merge into one; a
    /// request during a running pass is queued and runs right after it.
    private func request(_ reason: PassReason, after delay: Double) {
        guard isRunning else { return }
        if isPassing {
            queuedReason = Self.stronger(queuedReason, reason)
            return
        }
        let merged = Self.stronger(waitingReason, reason)
        waitingTask?.cancel()
        waitingReason = merged
        waitingTask = Task { [weak self] in
            if delay > 0 { try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
            guard !Task.isCancelled, let self else { return }
            self.waitingReason = nil
            await self.pass(merged)
        }
    }

    /// Any reason other than a calendar change asks the servers for fresh data,
    /// so keep that one when two requests merge.
    private static func stronger(_ a: PassReason?, _ b: PassReason) -> PassReason {
        guard let a else { return b }
        return a == .change ? b : a
    }

    // MARK: Pass

    private func pass(_ reason: PassReason, deferDeletes: Bool = false) async {
        guard isRunning else { return }
        if isPaused {
            note("Skipped \(reason.rawValue) pass: paused")
            return
        }
        isPassing = true
        lastChanges = PassChanges()
        defer {
            isPassing = false
            if let next = queuedReason {
                queuedReason = nil
                request(next, after: config.debounceSeconds)
            }
        }

        // A change notice means fresh data has already arrived. Every other
        // trigger asks the servers first; anything new comes in as a change.
        if reason != .change { bridge.refresh() }

        do {
            let first = try read()
            // Ends here for a device without the work calendar: nothing
            // below may run on its empty target.
            if config.onlyRemote {
                try await onlyRemotePass(reason, first: first, deferDeletes: deferDeletes)
                return
            }
            if first.snapshot.canSilence, !first.snapshot.loudBlockIDs.isEmpty, !silentTarget, config.writes {
                silentTarget = true
                defaults.set(true, forKey: Self.silentKey(config.targetID))
                note("\(label(reason)): blocks in this calendar get reminders, new blocks will be silent")
            }

            // The signed-in account first. The personal calendars are always
            // read on the device; only the work calendar may go another way.
            // A background pass on iPhone has about 30 seconds: while the
            // account only plans, it is not read there at all.
            if let remote, config.writes, config.remoteWrites || !deferDeletes {
                let answer = await remote.readWorkCalendar(
                    from: first.settings.windowStart, to: first.settings.windowEnd,
                    deviceExternalIDs: first.snapshot.targetExternalIDs, willWrite: config.remoteWrites, fresh: false,
                    only: false)
                guard isRunning, !isPaused else { return }
                switch answer {
                case .target(let target):
                    if config.remoteWrites {
                        try await remotePass(reason, first: first, target: target, remote: remote,
                                             deferDeletes: deferDeletes)
                        return
                    }
                    notePlanOnly(reason, first: first, target: target)
                case .skip(let why):
                    if config.remoteWrites {
                        note("\(label(reason)): no pass, \(why)")
                        return
                    }
                case .useDevice:
                    reportRemoteBlocks([])
                }
            }

            var plan = first.plan
            var snapshot = first.snapshot
            var unconfirmed = 0

            let pending = first.plan.pendingDeleteIDs
            if deferDeletes {
                let seen = waitingDeleteNonces
                plan = first.plan.confirmingDeletes(seenBefore: seen)
                waitingDeleteNonces = first.plan.waitingNonces(seenBefore: seen)
                lastChanges.waiting = waitingDeleteNonces.count
                if !waitingDeleteNonces.isEmpty {
                    note("\(label(reason)): \(waitingDeleteNonces.count) deletion(s) wait for the next pass")
                }
            } else if !pending.isEmpty {
                // New blocks, renames and removals the planner can justify from
                // this read alone (a moved plan, a duplicate, a block under a
                // meeting) go in right away. Plain deletions wait.
                let immediate = holdingNewBlocksAfterRemote(first.plan.withoutPendingDeletes, reason, quiet: true)
                if !immediate.isEmpty {
                    try execute(immediate, snapshot: first.snapshot, reason: reason)
                }
                note("\(label(reason)): \(pending.count) deletion(s) to confirm, reading again in \(Int(config.confirmDelaySeconds)) s")
                try? await Task.sleep(nanoseconds: UInt64(config.confirmDelaySeconds * 1_000_000_000))
                guard isRunning, !isPaused else { return }
                let second = try read()
                plan = second.plan.confirmingDeletes(from: first.plan)
                unconfirmed = second.plan.unconfirmedDeletes(from: first.plan)
                snapshot = second.snapshot
            }

            heldBackDeletes = nil
            if case .massDelete(let count)? = plan.heldBack {
                heldBackDeletes = count
                note("\(label(reason)): held back \(count) deletions, looks like a mass delete")
            }

            plan = holdingNewBlocksAfterRemote(plan, reason, quiet: false)
            if plan.isEmpty {
                note("\(label(reason)): in sync")
            } else {
                try execute(plan, snapshot: snapshot, reason: reason)
            }

            silenceBlocks(snapshot: snapshot, plan: plan, reason: reason)

            if unconfirmed > 0 {
                note("\(unconfirmed) deletion(s) seen only once, checking again")
                queuedReason = Self.stronger(queuedReason, .followUp)
            }
            lastPassAt = Date()
            lastError = nil
        } catch {
            lastError = "\(error)"
            // Build 6R: say what this pass did before it failed; until then
            // the line always said "No deletions were made".
            let done = lastChanges
            note("\(label(reason)): failed, \(error). This pass made: created \(done.created), deleted \(done.deleted), renamed \(done.renamed)")
        }
    }

    // MARK: Through the signed-in account

    /// A pass on a device that has the work calendar only in the account.
    /// No answer means no pass: blocks stay as they are.
    private func onlyRemotePass(_ reason: PassReason, first: (snapshot: Snapshot, plan: SyncPlan, settings: SyncSettings),
                                deferDeletes: Bool) async throws {
        guard config.writes else { return }
        // Only planning: not worth the 30 seconds of a background pass.
        guard config.remoteWrites || !deferDeletes else { return }
        let answer = await remote?.readWorkCalendar(
            from: first.settings.windowStart, to: first.settings.windowEnd,
            deviceExternalIDs: [], willWrite: config.remoteWrites, fresh: false, only: true)
        guard isRunning, !isPaused else { return }
        switch WorkRoute.decide(onlyThroughAccount: true, answer: answer) {
        case .account(let target):
            guard let remote else { return }
            if config.remoteWrites {
                try await remotePass(reason, first: first, target: target, remote: remote, deferDeletes: deferDeletes)
            } else {
                notePlanOnly(reason, first: first, target: target)
            }
        case .noPass(let why):
            note("\(label(reason)): no pass, \(why)")
        case .device:
            note("\(label(reason)): no pass, this device has no work calendar")
        }
    }

    /// The same pass as through the device: the same planner, the same two
    /// reads before a plain deletion, the same brake. Only the work calendar
    /// is read from and written to the account. The device's silent alarm is
    /// not used here: the account writes blocks without reminders itself.
    private func remotePass(_ reason: PassReason, first: (snapshot: Snapshot, plan: SyncPlan, settings: SyncSettings),
                            target: [TargetEvent], remote: WorkCalendarRemote, deferDeletes: Bool) async throws {
        var current = target
        var firstPlan = planThroughRemote(first.snapshot.sources, target: current, settings: first.settings,
                                          reason: reason, quiet: true)
        if !firstPlan.isEmpty {
            // Something to write: plan again on a fresh read, so a block
            // another device put in a moment ago is seen, not doubled.
            let fresh = await remote.readWorkCalendar(
                from: first.settings.windowStart, to: first.settings.windowEnd,
                deviceExternalIDs: first.snapshot.targetExternalIDs, willWrite: true, fresh: true,
                only: config.onlyRemote)
            guard isRunning, !isPaused else { return }
            guard case .target(let freshTarget) = fresh else {
                note("\(label(reason)): no pass, Google didn't answer a second read")
                return
            }
            current = freshTarget
            firstPlan = planThroughRemote(first.snapshot.sources, target: current, settings: first.settings,
                                          reason: reason, quiet: false)
        }
        var plan = firstPlan
        var unconfirmed = 0

        let pending = firstPlan.pendingDeleteIDs
        if deferDeletes {
            let seen = waitingDeleteNonces
            plan = firstPlan.confirmingDeletes(seenBefore: seen)
            waitingDeleteNonces = firstPlan.waitingNonces(seenBefore: seen)
            lastChanges.waiting = waitingDeleteNonces.count
            if !waitingDeleteNonces.isEmpty {
                note("\(label(reason)): \(waitingDeleteNonces.count) deletion(s) wait for the next pass")
            }
        } else if !pending.isEmpty {
            let immediate = firstPlan.withoutPendingDeletes
            if !immediate.isEmpty {
                guard await writeRemote(immediate, target: current, remote: remote, reason: reason) else { return }
            }
            note("\(label(reason)): \(pending.count) deletion(s) to confirm, reading again in \(Int(config.confirmDelaySeconds)) s")
            try? await Task.sleep(nanoseconds: UInt64(config.confirmDelaySeconds * 1_000_000_000))
            guard isRunning, !isPaused else { return }
            let second = try read()
            let again = await remote.readWorkCalendar(
                from: second.settings.windowStart, to: second.settings.windowEnd,
                deviceExternalIDs: second.snapshot.targetExternalIDs, willWrite: true, fresh: true,
                only: config.onlyRemote)
            guard isRunning, !isPaused else { return }
            guard case .target(let secondTarget) = again else {
                note("\(label(reason)): second read of Google failed, deletions wait for the next pass")
                lastPassAt = Date()
                return
            }
            let secondPlan = planThroughRemote(second.snapshot.sources, target: secondTarget, settings: second.settings,
                                               reason: reason, quiet: false)
            plan = secondPlan.confirmingDeletes(from: firstPlan)
            unconfirmed = secondPlan.unconfirmedDeletes(from: firstPlan)
            current = secondTarget
        }

        heldBackDeletes = nil
        if case .massDelete(let count)? = plan.heldBack {
            heldBackDeletes = count
            note("\(label(reason)): held back \(count) deletions, looks like a mass delete")
        }

        guard await writeRemote(plan, target: current, remote: remote, reason: reason) else { return }

        if unconfirmed > 0 {
            note("\(unconfirmed) deletion(s) seen only once, checking again")
            queuedReason = Self.stronger(queuedReason, .followUp)
        }
        lastPassAt = Date()
        lastError = nil
    }

    /// The planner on the account's calendar, with new blocks for slots
    /// whose meeting just went away held back for a while (`FlickerGuard`).
    private func planThroughRemote(_ sources: [SourceEvent], target: [TargetEvent], settings: SyncSettings,
                                   reason: PassReason, quiet: Bool) -> SyncPlan {
        let planned = SyncPlanner.plan(sources: sources, target: target, settings: settings)
        let (plan, held) = flicker.filter(planned, target: target, now: Date())
        if held > 0, !quiet {
            note("\(label(reason)): \(held) new block(s) wait, a meeting at that time was just cancelled")
        }
        return plan
    }

    /// Writes a plan through the account. False when the write stopped early:
    /// the pass ends there and the next pass reads again.
    private func writeRemote(_ plan: SyncPlan, target: [TargetEvent], remote: WorkCalendarRemote,
                             reason: PassReason) async -> Bool {
        let result = await remote.applyBlocks(plan, blockTitle: config.blockTitle)
        lastChanges.created += result.created
        lastChanges.deleted += result.deleted
        lastChanges.renamed += result.renamed
        if result.wroteSomething {
            defaults.set(Date(), forKey: Self.remoteWroteKey(config.targetID))
        }
        if result.wroteSomething || result.skipped > 0 {
            var text = "\(label(reason)): through Google created \(result.created), deleted \(result.deleted), renamed \(result.renamed)"
            if result.silenced > 0 { text += ", reminder taken off \(result.silenced)" }
            note(text)
        } else if result.stopped == nil {
            note("\(label(reason)): in sync")
        }

        var blocks = Set(target.filter { Marker(notes: $0.notes) != nil }.map(\.interval))
        blocks.subtract(result.deletedIntervals)
        blocks.formUnion(result.createdIntervals)
        reportRemoteBlocks(blocks)

        // Without the device's copy the first pass can have a month of
        // blocks to add. The rest follows at once, as long as this pass got
        // somewhere: an iPhone may not get another turn for hours.
        if config.onlyRemote, result.hasMore, result.created + result.deleted + result.renamed > 0 {
            queuedReason = Self.stronger(queuedReason, .followUp)
            lastError = nil
            note("\(label(reason)): more blocks to write, going on")
            return false
        }
        if let stopped = result.stopped {
            lastError = stopped
            note("\(label(reason)): stopped, \(stopped)")
            return false
        }
        return true
    }

    /// With writing to the account still off: what it would do, next to
    /// what the device does. Nothing is written to the account.
    private func notePlanOnly(_ reason: PassReason, first: (snapshot: Snapshot, plan: SyncPlan, settings: SyncSettings),
                              target: [TargetEvent]) {
        let planned = SyncPlanner.plan(sources: first.snapshot.sources, target: target, settings: first.settings)
        let (plan, held) = flicker.filter(planned, target: target, now: Date())
        let remoteShape = PlanShape(plan: plan, target: target)
        let deviceShape = PlanShape(plan: first.plan, target: first.snapshot.target)
        var text = "\(label(reason)): through Google would be \(remoteShape.summary)"
        if held > 0 { text += ", \(held) held" }
        if config.onlyRemote {
            note(text + ", no work calendar on this device (not written)")
            return
        }
        text += remoteShape == deviceShape ? ", same as device" : ", device: \(deviceShape.summary)"
        note(text + " (not written)")
    }

    /// After a write through the account the device's calendar may not show
    /// those blocks for up to 15 minutes. A device pass in that time would
    /// put a second block on the same plan, so it adds none until then.
    /// The same while a calendar that just came to this device is fetched.
    private func holdingNewBlocksAfterRemote(_ plan: SyncPlan, _ reason: PassReason, quiet: Bool) -> SyncPlan {
        if !plan.create.isEmpty, DeviceReturn.isSettling(targetID: config.targetID, defaults: defaults) {
            var held = plan
            held.create = []
            if !quiet {
                note("\(label(reason)): \(plan.create.count) new block(s) wait, the work calendar just came to this device")
            }
            return held
        }
        guard !plan.create.isEmpty,
              let wrote = defaults.object(forKey: Self.remoteWroteKey(config.targetID)) as? Date else { return plan }
        let since = Date().timeIntervalSince(wrote)
        guard since >= 0, since < Self.deviceWaitAfterRemote else { return plan }
        var held = plan
        held.create = []
        if !quiet {
            note("\(label(reason)): \(plan.create.count) new block(s) wait, Google got blocks \(Int(since / 60)) min ago")
        }
        return held
    }

    private func reportRemoteBlocks(_ blocks: Set<Interval>) {
        guard blocks != remoteBlocks else { return }
        remoteBlocks = blocks
        onRemoteBlocks?(blocks)
    }

    private func execute(_ plan: SyncPlan, snapshot: Snapshot, reason: PassReason) throws {
        guard config.writes else {
            note("\(label(reason)): would create \(plan.create.count), delete \(plan.deleteIDs.count), rename \(plan.renameIDs.count) (dry run)")
            return
        }
        let result: ApplyResult
        do {
            result = try bridge.apply(plan, snapshot: snapshot, targetID: config.targetID, blockTitle: config.blockTitle,
                                      silentBlocks: silentTarget && snapshot.canSilence)
        } catch BridgeError.partlyApplied(let done, let message) {
            lastChanges.created += done.created
            lastChanges.deleted += done.deleted
            lastChanges.renamed += done.renamed
            throw BridgeError.partlyApplied(done, message)
        }
        lastChanges.created += result.created
        lastChanges.deleted += result.deleted
        lastChanges.renamed += result.renamed
        note("\(label(reason)): created \(result.created), deleted \(result.deleted), renamed \(result.renamed)")
        for line in result.skipped { note("  skipped: \(line)") }
    }

    /// Build 1.0.1 (6S): own blocks that could still ring get the silent
    /// alarm, once per block and launch. Blocks this pass deletes or renames
    /// are left out: a rename sets the alarm itself.
    /// A failure here is noted and the pass still counts as done (review
    /// 2026-12-02, 3): the blocks themselves are fine.
    private func silenceBlocks(snapshot: Snapshot, plan: SyncPlan, reason: PassReason) {
        guard config.writes, snapshot.canSilence else { return }
        let handled = Set(plan.deleteIDs).union(plan.renameIDs)
        var nonceByID: [String: String] = [:]
        for event in snapshot.target {
            if let marker = Marker(notes: event.notes) { nonceByID[event.id] = marker.nonce }
        }
        // Forget codes of blocks that are gone, so the kept list stays small.
        let present = Set(nonceByID.values)
        let kept = silencedNonces.intersection(present)
        if kept.count != silencedNonces.count {
            silencedNonces = kept
            defaults.set(Array(kept).sorted(), forKey: Self.silencedKey(config.targetID))
        }
        var ids: [String] = []
        var stubborn = 0
        for id in snapshot.loudBlockIDs.sorted() where !handled.contains(id) {
            guard let nonce = nonceByID[id] else { continue }
            if silencedNonces.contains(nonce) { stubborn += 1; continue }
            ids.append(id)
        }
        if stubborn != lastStubborn, stubborn > 0 {
            note("\(label(reason)): \(stubborn) block(s) still have a reminder after one try, left for the next launch")
        }
        lastStubborn = stubborn
        guard !ids.isEmpty else { return }
        for id in ids { if let nonce = nonceByID[id] { silencedNonces.insert(nonce) } }
        defaults.set(Array(silencedNonces).sorted(), forKey: Self.silencedKey(config.targetID))
        do {
            let count = try bridge.silence(ids, snapshot: snapshot, targetID: config.targetID)
            note("\(label(reason)): \(count) block(s) set to no reminder")
        } catch {
            note("\(label(reason)): couldn't set blocks to no reminder, \(error)")
        }
    }

    private func read() throws -> (snapshot: Snapshot, plan: SyncPlan, settings: SyncSettings) {
        let now = Date()
        let end = now.addingTimeInterval(Double(config.days) * 86_400)
        let settings = SyncSettings(
            blockTitle: config.blockTitle,
            visibleSourceIDs: Set(config.visibleSourceIDs ?? config.sourceIDs.map { config.sourceKeys[$0] ?? $0 }),
            windowStart: now,
            windowEnd: end,
            skipAllDay: config.skipAllDay,
            skipFree: config.skipFree,
            skipDeclined: config.skipDeclined,
            removedSourceIDs: Set(config.removedSourceIDs)
        )
        let snapshot = try bridge.snapshot(sourceIDs: config.sourceIDs, keys: config.sourceKeys, targetID: config.onlyRemote ? nil : config.targetID, from: now, to: end)
        // No device plan without the device's calendar: against an empty
        // target it would be "add everything".
        let plan = config.onlyRemote ? SyncPlan()
            : SyncPlanner.plan(sources: snapshot.sources, target: snapshot.target, settings: settings)
        return (snapshot, plan, settings)
    }

    private func label(_ reason: PassReason) -> String {
        "Pass (\(reason.rawValue))"
    }

    private func note(_ text: String) {
        let entry = EngineLogEntry(date: Date(), text: text)
        log.append(entry)
        if log.count > 100 { log.removeFirst(log.count - 100) }
        onLog?(entry)
    }
}
