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
}
