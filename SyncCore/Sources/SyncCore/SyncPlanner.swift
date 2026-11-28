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
    /// The part of `deleteIDs` that is safe without reading the calendars a
    /// second time: duplicates, blocks under a real meeting, and one old block
    /// per new block from the same personal calendar (a moved plan).
    public var immediateDeleteIDs: [String] = []
    /// The random code from the marker of every block in `deleteIDs`.
    /// Event ids change after a sync, the code does not, so a deletion that
    /// must wait for the next pass is remembered by its code.
    public var deleteNonceByID: [String: String] = [:]
    public var heldBack: HeldBack? = nil

    /// Deletions that should wait for a second read to agree.
    public var pendingDeleteIDs: [String] {
        let immediate = Set(immediateDeleteIDs)
        return deleteIDs.filter { !immediate.contains($0) }
    }

    /// This plan with the waiting deletions taken out.
    public var withoutPendingDeletes: SyncPlan {
        var plan = self
        plan.deleteIDs = immediateDeleteIDs
        return plan
    }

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
        var removed: [(id: String, nonce: String)] = []
        for event in target {
            guard event.interval.overlaps(start: settings.windowStart, end: settings.windowEnd) else { continue }
            if let marker = Marker(notes: event.notes), settings.removedSourceIDs.contains(marker.sourceID) {
                // A block of a removed source never counts as ours: it goes,
                // and a plan still wanted at that time gets a new block.
                removed.append((id: event.id, nonce: marker.nonce))
            } else if let marker = Marker(notes: event.notes) {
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
        for block in removed {
            plan.deleteIDs.append(block.id)
            plan.immediateDeleteIDs.append(block.id)
            plan.deleteNonceByID[block.id] = block.nonce
        }
        var orphans: [(id: String, interval: Interval, sourceID: String, underMeeting: Bool)] = []
        var keptCount = 0

        // 4. Walk our blocks: drop duplicates, keep what is wanted, mark orphans.
        for interval in ours.keys.sorted() {
            let group = (ours[interval] ?? []).sorted { a, b in
                if a.marker.nonce != b.marker.nonce { return a.marker.nonce < b.marker.nonce }
                return a.event.id < b.event.id
            }
            guard let keeper = group.first else { continue }
            let duplicates = group.dropFirst().map { $0.event.id }
            plan.deleteIDs.append(contentsOf: duplicates)
            plan.immediateDeleteIDs.append(contentsOf: duplicates)
            for duplicate in group.dropFirst() {
                plan.deleteNonceByID[duplicate.event.id] = duplicate.marker.nonce
            }
            keptCount += 1

            if desired[interval] != nil {
                desired[interval] = nil
                if keeper.event.title != settings.blockTitle {
                    plan.renameIDs.append(keeper.event.id)
                }
            } else if settings.visibleSourceIDs.contains(keeper.marker.sourceID) {
                // Only a device that can see the block's source may remove it.
                plan.deleteNonceByID[keeper.event.id] = keeper.marker.nonce
                orphans.append((
                    id: keeper.event.id,
                    interval: interval,
                    sourceID: keeper.marker.sourceID,
                    underMeeting: foreign.contains(interval)
                ))
            }
        }

        // 5. Create what is still missing.
        var newBlocks: [(interval: Interval, sourceID: String)] = []
        for interval in desired.keys.sorted() {
            guard let sourceID = desired[interval] else { continue }
            let marker = Marker(sourceID: sourceID, nonce: makeNonce())
            plan.create.append(BlockToCreate(interval: interval, title: settings.blockTitle, notes: marker.notes))
            newBlocks.append((interval: interval, sourceID: sourceID))
        }

        // 6. Decide which removals need no second read.
        //    A block under a real meeting does not depend on the personal
        //    calendars at all. Every new block proves its personal calendar
        //    loaded, so it may take away one old block from that calendar:
        //    the one that starts closest to it. A calendar that came back
        //    half empty brings no new blocks, so its removals all wait.
        var justified: [String] = []
        var waiting: [(id: String, interval: Interval, sourceID: String)] = []
        for orphan in orphans {
            if orphan.underMeeting {
                justified.append(orphan.id)
            } else {
                waiting.append((id: orphan.id, interval: orphan.interval, sourceID: orphan.sourceID))
            }
        }
        for newBlock in newBlocks {
            let candidates = waiting.indices.filter { waiting[$0].sourceID == newBlock.sourceID }
            let closest = candidates.min { a, b in
                let distanceA = abs(waiting[a].interval.start.timeIntervalSince(newBlock.interval.start))
                let distanceB = abs(waiting[b].interval.start.timeIntervalSince(newBlock.interval.start))
                if distanceA != distanceB { return distanceA < distanceB }
                return waiting[a].id < waiting[b].id
            }
            guard let index = closest else { continue }
            justified.append(waiting[index].id)
            waiting.remove(at: index)
        }

        // 7. Brake: a pass that wants to wipe most blocks is probably looking
        //    at a calendar that failed to load. Only the removals nothing
        //    justifies count, so moving a whole series at once is not held.
        let unjustified = waiting.count
        let isMassDelete = unjustified >= settings.massDeleteMinimum
            && Double(unjustified) > settings.massDeleteLimit * Double(keptCount)
        if isMassDelete && !allowMassDelete {
            plan.heldBack = .massDelete(count: orphans.count)
            for orphan in orphans { plan.deleteNonceByID[orphan.id] = nil }
        } else {
            plan.deleteIDs.append(contentsOf: orphans.map(\.id))
            plan.immediateDeleteIDs.append(contentsOf: justified)
        }

        return plan
    }

    /// Remove all blocks: every event in the work calendar that carries the
    /// Holds marker goes, whichever device or personal calendar placed it.
    /// This is the one place where the "only the device that sees the source
    /// may delete" rule does not apply, because the person asked for all of
    /// them. Events without the marker are never part of it.
    public static func removeAll(target: [TargetEvent]) -> SyncPlan {
        var plan = SyncPlan()
        for event in target.sorted(by: { $0.interval < $1.interval || ($0.interval == $1.interval && $0.id < $1.id) }) {
            guard let marker = Marker(notes: event.notes) else { continue }
            plan.deleteIDs.append(event.id)
            plan.immediateDeleteIDs.append(event.id)
            plan.deleteNonceByID[event.id] = marker.nonce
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
