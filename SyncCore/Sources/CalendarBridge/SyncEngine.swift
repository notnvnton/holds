import EventKit
import Foundation
import Observation
import SyncCore
#if os(macOS)
import AppKit
#endif

public struct EngineConfig: Sendable {
    public var sourceIDs: [String]
    public var targetID: String
    public var blockTitle: String
    /// How far ahead blocks are kept, in days.
    public var days: Int
    /// Safety-net timer. The app offers 15, 30 or 60 minutes.
    public var timerMinutes: Int
    /// Calendar changes often come in bursts. Wait this long after the last one.
    public var debounceSeconds: Double
    /// Pause between the two reads that must agree before a block is deleted.
    public var confirmDelaySeconds: Double
    /// After the Mac wakes, the network needs a moment.
    public var wakeDelaySeconds: Double
    /// False: plan and log only, never write.
    public var writes: Bool
    public var schedulerIdentifier: String

    public init(
        sourceIDs: [String],
        targetID: String,
        blockTitle: String = "Busy 🔒",
        days: Int = 14,
        timerMinutes: Int = 15,
        debounceSeconds: Double = 3,
        confirmDelaySeconds: Double = 20,
        wakeDelaySeconds: Double = 10,
        writes: Bool,
        schedulerIdentifier: String = "de.ahodge.holds.sync"
    ) {
        self.sourceIDs = sourceIDs
        self.targetID = targetID
        self.blockTitle = blockTitle
        self.days = days
        self.timerMinutes = timerMinutes
        self.debounceSeconds = debounceSeconds
        self.confirmDelaySeconds = confirmDelaySeconds
        self.wakeDelaySeconds = wakeDelaySeconds
        self.writes = writes
        self.schedulerIdentifier = schedulerIdentifier
    }
}

public enum PassReason: String, Sendable {
    case start, change, timer, wake, manual, followUp = "follow-up"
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

    @ObservationIgnored public var onLog: ((EngineLogEntry) -> Void)?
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

    private func pass(_ reason: PassReason) async {
        guard isRunning else { return }
        if isPaused {
            note("Skipped \(reason.rawValue) pass: paused")
            return
        }
        isPassing = true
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
            var plan = first.plan
            var snapshot = first.snapshot
            var unconfirmed = 0

            if !first.plan.deleteIDs.isEmpty {
                note("\(label(reason)): \(first.plan.deleteIDs.count) deletion(s) to confirm, reading again in \(Int(config.confirmDelaySeconds)) s")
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
            } else if !config.writes {
                note("\(label(reason)): would create \(plan.create.count), delete \(plan.deleteIDs.count), rename \(plan.renameIDs.count) (dry run)")
            } else {
                let result = try bridge.apply(plan, snapshot: snapshot, targetID: config.targetID, blockTitle: config.blockTitle)
                note("\(label(reason)): created \(result.created), deleted \(result.deleted), renamed \(result.renamed)")
                for line in result.skipped { note("  skipped: \(line)") }
            }

            if unconfirmed > 0 {
                note("\(unconfirmed) deletion(s) seen only once, checking again")
                queuedReason = Self.stronger(queuedReason, .followUp)
            }
            lastPassAt = Date()
            lastError = nil
        } catch {
            lastError = "\(error)"
            note("\(label(reason)): failed, \(error). Nothing was written.")
        }
    }

    private func read() throws -> (snapshot: Snapshot, plan: SyncPlan) {
        let now = Date()
        let end = now.addingTimeInterval(Double(config.days) * 86_400)
        let settings = SyncSettings(
            blockTitle: config.blockTitle,
            visibleSourceIDs: Set(config.sourceIDs),
            windowStart: now,
            windowEnd: end
        )
        let snapshot = try bridge.snapshot(sourceIDs: config.sourceIDs, targetID: config.targetID, from: now, to: end)
        let plan = SyncPlanner.plan(sources: snapshot.sources, target: snapshot.target, settings: settings)
        return (snapshot, plan)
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
