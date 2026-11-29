import Foundation
import SyncCore
import WidgetKit

/// Keeps the My day widget's snapshot fresh (stage 5, build 5B): today and
/// tomorrow, written to the shared App Group.
///
/// The widget is asked to redraw only when the rows changed, or when the
/// snapshot it holds may already say "Open Holds to update". Redraws asked
/// for in the background count against the widget's daily budget, so a
/// snapshot that only got older is rewritten quietly.
@MainActor
final class WidgetFeed {
    /// A snapshot is rewritten at least this often while Holds runs, so the
    /// widget never calls a fresh day old.
    private static let rewriteAfter: TimeInterval = 30 * 60

    /// `reminders` nil: not read yet in this launch, so the ones the widget
    /// already shows are kept (build 5E).
    func publish(_ dayItems: [DayItem]?, reminders: [ReminderItem]? = [], now: Date = Date()) {
        // nil: the calendars could not be read (for example, a locked
        // iPhone). The widget keeps what it has.
        guard let dayItems else { return }
        let old = WidgetSnapshotStore.load()
        var snapshot = WidgetSnapshot(madeAt: now, dayItems: dayItems, reminders: reminders ?? [])
        if reminders == nil, let old {
            let kept = old.items.filter { $0.status == .reminder }
            snapshot = WidgetSnapshot(madeAt: now, items: snapshot.items + kept)
        }
        let rowsChanged = old?.items != snapshot.items
        let aging = old.map { now.timeIntervalSince($0.madeAt) >= Self.rewriteAfter } ?? true
        guard rowsChanged || aging else { return }
        let wasStale = old.map { $0.isStale(at: now) } ?? true
        guard WidgetSnapshotStore.save(snapshot) else { return }
        if rowsChanged || wasStale {
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    /// Build 6K: Holds came onto the screen or is leaving it. While Holds is
    /// in the foreground a reload does not count against the widget's daily
    /// budget (Apple, "Keeping a widget up to date"), so the widget reads
    /// the day again now, with whatever was changed in Holds.
    func reloadNow() {
        WidgetCenter.shared.reloadAllTimelines()
    }
}
