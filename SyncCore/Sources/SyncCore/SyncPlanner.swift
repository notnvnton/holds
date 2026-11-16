import Foundation

public struct BlockToCreate: Equatable, Sendable {
    public let interval: Interval
    public let title: String
    public let notes: String
}

public enum HeldBack: Equatable, Sendable {
    /// The pass wanted to delete this many blocks at once and was stopped.
    /// Run again with `allowMassDelete: true` once a second pass agrees.
    case massDelete(count: Int)
}

/// What one sync pass should do to the work calendar.
public struct SyncPlan: Equatable, Sendable {
    public var create: [BlockToCreate] = []
    public var deleteIDs: [String] = []
    /// Blocks whose title should be set to the current `blockTitle`.
    public var renameIDs: [String] = []
    public var heldBack: HeldBack? = nil

    public var isEmpty: Bool { create.isEmpty && deleteIDs.isEmpty && renameIDs.isEmpty }

    public init() {}
}

/// The whole sync idea in one place: the work calendar should hold exactly one
/// block for every busy interval in the personal calendars. Events are never
/// matched by identifier, only by their time.
public enum SyncPlanner {

    public static func plan(
        sources: [SourceEvent],
        target: [TargetEvent],
        settings: SyncSettings,
        allowMassDelete: Bool = false,
        makeNonce: () -> String = { SyncPlanner.randomNonce() }
    ) -> SyncPlan {

        // 1. Intervals the personal calendars want blocked.
        var desired: [Interval: String] = [:]
        for event in sources.sorted(by: { $0.sourceID < $1.sourceID }) {
            guard wantsBlock(event, settings) else { continue }
            if desired[event.interval] == nil {
                desired[event.interval] = event.sourceID
            }
        }

        // 2. Split the work calendar into our blocks and everything else.
        var ours: [Interval: [(event: TargetEvent, marker: Marker)]] = [:]
        var foreign = Set<Interval>()
        for event in target {
            guard event.interval.overlaps(start: settings.windowStart, end: settings.windowEnd) else { continue }
            if let marker = Marker(notes: event.notes) {
                ours[event.interval, default: []].append((event: event, marker: marker))
            } else if !event.isAllDay {
                foreign.insert(event.interval)
            }
        }

        // 3. A slot that already holds a real event needs no block.
        for interval in foreign {
            desired[interval] = nil
        }

        var plan = SyncPlan()
        var orphanIDs: [String] = []
        var keptCount = 0

        // 4. Walk our blocks: drop duplicates, keep what is wanted, mark orphans.
        for interval in ours.keys.sorted() {
            let group = (ours[interval] ?? []).sorted { a, b in
                if a.marker.nonce != b.marker.nonce { return a.marker.nonce < b.marker.nonce }
                return a.event.id < b.event.id
            }
            guard let keeper = group.first else { continue }
            plan.deleteIDs.append(contentsOf: group.dropFirst().map { $0.event.id })
            keptCount += 1

            if desired[interval] != nil {
                desired[interval] = nil
                if keeper.event.title != settings.blockTitle {
                    plan.renameIDs.append(keeper.event.id)
                }
            } else if settings.visibleSourceIDs.contains(keeper.marker.sourceID) {
                // Only a device that can see the block's source may remove it.
                orphanIDs.append(keeper.event.id)
            }
        }

        // 5. Brake: a pass that wants to wipe most blocks is probably looking
        //    at a calendar that failed to load.
        let isMassDelete = orphanIDs.count >= settings.massDeleteMinimum
            && Double(orphanIDs.count) > settings.massDeleteLimit * Double(keptCount)
        if isMassDelete && !allowMassDelete {
            plan.heldBack = .massDelete(count: orphanIDs.count)
        } else {
            plan.deleteIDs.append(contentsOf: orphanIDs)
        }

        // 6. Create what is still missing.
        for interval in desired.keys.sorted() {
            guard let sourceID = desired[interval] else { continue }
            let marker = Marker(sourceID: sourceID, nonce: makeNonce())
            plan.create.append(BlockToCreate(interval: interval, title: settings.blockTitle, notes: marker.notes))
        }

        return plan
    }

    /// Skip rules only, without looking at the sync window.
    static func passesRules(_ event: SourceEvent, _ settings: SyncSettings) -> Bool {
        if event.hasHoldsMarker { return false }
        if event.interval.isEmpty { return false }
        if settings.skipAllDay && event.isAllDay { return false }
        if settings.skipFree && event.isFree { return false }
        if settings.skipDeclined && event.isDeclined { return false }
        return true
    }

    static func wantsBlock(_ event: SourceEvent, _ settings: SyncSettings) -> Bool {
        guard settings.visibleSourceIDs.contains(event.sourceID) else { return false }
        guard passesRules(event, settings) else { return false }
        return event.interval.overlaps(start: settings.windowStart, end: settings.windowEnd)
    }

    public static func randomNonce() -> String {
        String(UInt32.random(in: 0...UInt32.max), radix: 16)
    }
}
