import Foundation

extension SyncPlan {
    /// Keeps the deletions an earlier read also asked for, plus the ones this
    /// read can justify on its own (`immediateDeleteIDs`).
    ///
    /// A plain deletion goes ahead only when two reads some seconds apart agree
    /// that its personal plan is gone. A calendar that is half-loaded for a
    /// moment then costs nothing: the second read disagrees and the block stays.
    public func confirmingDeletes(from earlier: SyncPlan) -> SyncPlan {
        let agreed = Set(earlier.deleteIDs).union(immediateDeleteIDs)
        var confirmed = self
        confirmed.deleteIDs = deleteIDs.filter { agreed.contains($0) }
        return confirmed
    }

    /// Deletions this plan wants that the earlier read did not.
    /// They wait for the next pass to be confirmed.
    public func unconfirmedDeletes(from earlier: SyncPlan) -> Int {
        deleteIDs.count - confirmingDeletes(from: earlier).deleteIDs.count
    }

    // MARK: Confirmed by the next pass (iPhone in the background)

    /// The marker codes of every block this plan wants to delete.
    /// Saved after a pass; the next pass confirms against them.
    public var deleteNonces: Set<String> {
        Set(deleteIDs.compactMap { deleteNonceByID[$0] })
    }

    /// The same check as `confirmingDeletes(from:)`, but the earlier read is a
    /// pass that ran some time ago, possibly in an earlier launch of the app.
    /// Its deletions are known only by marker code, because event ids may
    /// have changed in between. In the background iOS gives too little time
    /// to wait for a second read inside one pass.
    public func confirmingDeletes(seenBefore nonces: Set<String>) -> SyncPlan {
        let immediate = Set(immediateDeleteIDs)
        var confirmed = self
        confirmed.deleteIDs = deleteIDs.filter { id in
            if immediate.contains(id) { return true }
            guard let nonce = deleteNonceByID[id] else { return false }
            return nonces.contains(nonce)
        }
        return confirmed
    }

    /// Marker codes of the deletions that still wait after this pass: wanted
    /// now, not confirmed. The next pass needs them.
    public func waitingNonces(seenBefore nonces: Set<String>) -> Set<String> {
        let done = Set(confirmingDeletes(seenBefore: nonces).deleteIDs)
        return Set(deleteIDs.filter { !done.contains($0) }.compactMap { deleteNonceByID[$0] })
    }
}
