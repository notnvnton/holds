import Foundation

/// Build 10A.3a: what a plan would do, without the event ids. Two reads of
/// the same work calendar give different ids (the device's and Google's), so
/// plans are compared by what they mean: which intervals get a new block, and
/// which blocks (by the code in their marker) go or get renamed.
public struct PlanShape: Equatable, Sendable {
    public let create: Set<Interval>
    public let delete: Set<String>
    public let rename: Set<String>
    public let heldBack: Bool

    public init(plan: SyncPlan, target: [TargetEvent]) {
        var codeByID: [String: String] = [:]
        for event in target {
            if let marker = Marker(notes: event.notes) { codeByID[event.id] = marker.nonce }
        }
        create = Set(plan.create.map(\.interval))
        delete = Set(plan.deleteIDs.map { codeByID[$0] ?? plan.deleteNonceByID[$0] ?? "?\($0.count)" })
        rename = Set(plan.renameIDs.map { codeByID[$0] ?? "?\($0.count)" })
        heldBack = plan.heldBack != nil
    }

    public var isEmpty: Bool { create.isEmpty && delete.isEmpty && rename.isEmpty && !heldBack }

    /// Words and numbers only, safe for the log: "in sync" or
    /// "create 1, delete 0, rename 0" (", held back" when the brake stopped it).
    public var summary: String {
        if isEmpty { return "in sync" }
        var text = "create \(create.count), delete \(delete.count), rename \(rename.count)"
        if heldBack { text += ", held back" }
        return text
    }

    /// Blocks Holds recognises in a work calendar read: events whose notes
    /// carry the marker. The device and Google reads should agree on it.
    public static func blockCount(_ target: [TargetEvent]) -> Int {
        target.filter { Marker(notes: $0.notes) != nil }.count
    }
}
