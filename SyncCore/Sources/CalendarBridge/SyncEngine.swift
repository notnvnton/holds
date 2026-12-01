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

/// Build 10A.3a: what the first read of a pass saw, handed to the app so it
/// can read the same work calendar from Google and compare. The engine itself
/// knows nothing about Google; its writes and brakes do not change.
public struct PassRead: Sendable {
    public let reason: PassReason
    public let sources: [SourceEvent]
    public let settings: SyncSettings
    public let plan: SyncPlan
    public let target: [TargetEvent]
    public let targetExternalIDs: Set<String>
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
    /// Build 10A.3a: called once per pass, right after the first read, before
    /// anything is written. Must not block: the app starts its own task.
    @ObservationIgnored public var onFirstRead: ((PassRead) -> Void)?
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

    public init(bridge: CalendarBridge, config: EngineConfig) {
        self.bridge = bridge
        self.config = config
    }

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
            onFirstRead?(PassRead(reason: reason, sources: first.snapshot.sources, settings: first.settings,
                                  plan: first.plan, target: first.snapshot.target,
                                  targetExternalIDs: first.snapshot.targetExternalIDs))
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
                let immediate = first.plan.withoutPendingDeletes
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

            if plan.isEmpty {
                note("\(label(reason)): in sync")
            } else {
                try execute(plan, snapshot: snapshot, reason: reason)
            }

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

    private func execute(_ plan: SyncPlan, snapshot: Snapshot, reason: PassReason) throws {
        guard config.writes else {
            note("\(label(reason)): would create \(plan.create.count), delete \(plan.deleteIDs.count), rename \(plan.renameIDs.count) (dry run)")
            return
        }
        let result: ApplyResult
        do {
            result = try bridge.apply(plan, snapshot: snapshot, targetID: config.targetID, blockTitle: config.blockTitle)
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
        let snapshot = try bridge.snapshot(sourceIDs: config.sourceIDs, keys: config.sourceKeys, targetID: config.targetID, from: now, to: end)
        let plan = SyncPlanner.plan(sources: snapshot.sources, target: snapshot.target, settings: settings)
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
