import Foundation
@testable import SyncCore

private let berlinFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = TimeZone(identifier: "Europe/Berlin")
    formatter.dateFormat = "yyyy-MM-dd HH:mm"
    return formatter
}()

/// "2026-11-19 15:00" in Berlin time.
func at(_ text: String) -> Date {
    guard let date = berlinFormatter.date(from: text) else {
        fatalError("Bad test date: \(text)")
    }
    return date
}

func slot(_ start: String, _ end: String) -> Interval {
    Interval(start: at(start), end: at(end))
}

func makeSettings(title: String = "Busy 🔒", visible: Set<String> = ["home"]) -> SyncSettings {
    SyncSettings(
        blockTitle: title,
        visibleSourceIDs: visible,
        windowStart: at("2026-11-16 00:00"),
        windowEnd: at("2027-02-14 00:00")
    )
}

/// An event in a personal calendar.
func personal(
    _ title: String,
    _ start: String,
    _ end: String,
    source: String = "home",
    allDay: Bool = false,
    free: Bool = false,
    declined: Bool = false,
    marker: Bool = false
) -> SourceEvent {
    SourceEvent(
        sourceID: source,
        interval: slot(start, end),
        title: title,
        isAllDay: allDay,
        isFree: free,
        isDeclined: declined,
        hasHoldsMarker: marker
    )
}

/// A Holds block that already exists in the work calendar.
func block(
    _ id: String,
    _ start: String,
    _ end: String,
    source: String = "home",
    nonce: String = "aa",
    title: String = "Busy 🔒",
    extraNotes: String = ""
) -> TargetEvent {
    TargetEvent(
        id: id,
        interval: slot(start, end),
        title: title,
        notes: Marker(sourceID: source, nonce: nonce).notes + extraNotes
    )
}

/// A real work meeting: no Holds marker.
func meeting(_ id: String, _ title: String, _ start: String, _ end: String, notes: String? = nil) -> TargetEvent {
    TargetEvent(id: id, interval: slot(start, end), title: title, notes: notes)
}

func makePlan(
    _ sources: [SourceEvent],
    _ target: [TargetEvent],
    settings: SyncSettings = makeSettings(),
    allowMassDelete: Bool = false
) -> SyncPlan {
    SyncPlanner.plan(
        sources: sources,
        target: target,
        settings: settings,
        allowMassDelete: allowMassDelete,
        makeNonce: { "n1" }
    )
}
