import CalendarBridge
import EventKit
import Foundation
import SyncCore

/// Until the app replaces n8n (stage 7), this tool writes only to a calendar
/// with exactly this name.
let allowedTargetTitle = "Holds Test"

struct Options {
    var command = ""
    var sourceIDs: [String] = []
    var targetID = ""
    var days = 14
    var title = "Busy 🔒"
    var allowMassDelete = false
    /// Seconds to wait after asking the system to refresh. 0 means no refresh.
    var refreshWait = 0
    var timerMinutes = 15
    var writes = false
    /// alarm-probe: "create", "check" or "remove".
    var probeAction = "create"
    /// alarm-probe: put the events within the next half hour instead of tomorrow morning.
    var probeSoon = false
}

/// Stage 10 probe: the only calendar alarm-probe touches.
let probeCalendarTitle = "Holds Probe"
let probeTitlePrefix = "Alarm probe"

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data(("Error: " + message + "\n").utf8))
    exit(1)
}

func usage() -> Never {
    print("""
    holds-cli calendars
    holds-cli ids --source <id> [--days 14]
    holds-cli alarm-probe --target <id> [--soon | --check | --remove]
    holds-cli plan --source <id> [--source <id>] --target <id> [--days 14] [--title "Busy 🔒"] [--refresh 20]
    holds-cli run  --source <id> [--source <id>] --target <id> [--days 14] [--title "Busy 🔒"] [--allow-mass-delete]

    holds-cli watch --source <id> [--source <id>] --target <id> [--days 14] [--title "Busy 🔒"] [--interval 15] [--write]

    plan   shows what would change and writes nothing.
    run    makes the changes. Only a calendar named "\(allowedTargetTitle)" is accepted.
    watch  keeps running like the app will, until Ctrl+C. Without --write it only logs.
    ids    prints the identifiers of every event in one calendar, from yesterday on. Writes nothing.
    alarm-probe  puts three test events tomorrow 09:00, 09:30 and 10:00 in "\(probeCalendarTitle)",
           or with --soon 15, 20 and 25 minutes from now:
           A leaves alerts untouched, B sets an empty alert list, C sets one alert far in the past.
           --check prints their alerts, --remove deletes them, from yesterday to tomorrow.
           Only "\(probeCalendarTitle)" is accepted.
    """)
    exit(2)
}

func parseOptions() -> Options {
    var options = Options()
    var args = Array(CommandLine.arguments.dropFirst())
    guard !args.isEmpty else { usage() }
    options.command = args.removeFirst()

    func value(for flag: String) -> String {
        guard !args.isEmpty else { fail("\(flag) needs a value") }
        return args.removeFirst()
    }

    while !args.isEmpty {
        let flag = args.removeFirst()
        switch flag {
        case "--source": options.sourceIDs.append(value(for: flag))
        case "--target": options.targetID = value(for: flag)
        case "--title": options.title = value(for: flag)
        case "--days":
            guard let days = Int(value(for: flag)), days > 0, days <= 365 else { fail("--days must be 1 to 365") }
            options.days = days
        case "--allow-mass-delete": options.allowMassDelete = true
        case "--refresh":
            guard let wait = Int(value(for: flag)), wait >= 0, wait <= 120 else { fail("--refresh must be 0 to 120 seconds") }
            options.refreshWait = wait
        case "--interval":
            guard let minutes = Int(value(for: flag)), minutes >= 1, minutes <= 60 else { fail("--interval must be 1 to 60 minutes") }
            options.timerMinutes = minutes
        case "--write": options.writes = true
        case "--check": options.probeAction = "check"
        case "--remove": options.probeAction = "remove"
        case "--soon": options.probeSoon = true
        default: fail("unknown option \(flag)")
        }
    }
    return options
}

func stamp(_ interval: Interval) -> String {
    let day = DateFormatter()
    day.locale = Locale(identifier: "en_US_POSIX")
    day.dateFormat = "EEE dd.MM HH:mm"
    let time = DateFormatter()
    time.locale = Locale(identifier: "en_US_POSIX")
    time.dateFormat = "HH:mm"
    let sameDay = Calendar.current.isDate(interval.start, inSameDayAs: interval.end)
    return day.string(from: interval.start) + " to " + (sameDay ? time : day).string(from: interval.end)
}

func printPlan(_ plan: SyncPlan, snapshot: Snapshot) {
    let targetByID = Dictionary(snapshot.target.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    print("Plan: create \(plan.create.count), delete \(plan.deleteIDs.count), rename \(plan.renameIDs.count)")
    for block in plan.create { print("  + \(stamp(block.interval))") }
    for id in plan.deleteIDs {
        if let event = targetByID[id] { print("  - \(stamp(event.interval))") }
    }
    for id in plan.renameIDs {
        if let event = targetByID[id] { print("  ~ \(stamp(event.interval))") }
    }
    if case .massDelete(let count)? = plan.heldBack {
        print("Held back: \(count) deletions look like a mass delete. Nothing is deleted without --allow-mass-delete.")
    }
    if plan.isEmpty && plan.heldBack == nil { print("Nothing to do: the calendars are in sync.") }
}

@main
struct HoldsCLI {
    @MainActor
    static func main() async {
        let options = parseOptions()
        let bridge = CalendarBridge()

        guard await bridge.requestAccess() else {
            fail("no calendar access. Allow it in System Settings, Privacy & Security, Calendars.")
        }

        switch options.command {
        case "calendars":
            for calendar in bridge.calendars() {
                let mode = calendar.allowsContentModifications ? "writable" : "read-only"
                print("[\(calendar.source.title)] \(calendar.title)  (\(mode))  id: \(calendar.calendarIdentifier)")
            }

        case "ids":
            // Stage 10 probe: does calendarItemExternalIdentifier match Google's iCalUID?
            guard options.sourceIDs.count == 1 else { usage() }
            do {
                let calendar = try bridge.calendar(id: options.sourceIDs[0])
                let start = Calendar.current.date(byAdding: .day, value: -1, to: Calendar.current.startOfDay(for: Date()))!
                let end = Calendar.current.date(byAdding: .day, value: options.days, to: start)!
                let predicate = bridge.store.predicateForEvents(withStart: start, end: end, calendars: [calendar])
                let events = bridge.store.events(matching: predicate).sorted { $0.startDate < $1.startDate }
                let clock = DateFormatter()
                clock.locale = Locale(identifier: "en_US_POSIX")
                clock.dateFormat = "yyyy-MM-dd HH:mm"
                print("Calendar: \"\(calendar.title)\" [\(calendar.source.title)], \(events.count) events")
                for event in events {
                    let repeats = event.hasRecurrenceRules ? (event.isDetached ? "moved occurrence" : "repeats") : "single"
                    let guests = event.attendees?.count ?? 0
                    let mine = event.attendees?.first(where: { $0.isCurrentUser }).map { " my answer: \($0.participantStatus.rawValue)" } ?? ""
                    print("""
                    ---
                    \(clock.string(from: event.startDate))  \(event.title ?? "(no title)")  [\(repeats), \(guests) guests\(mine)]
                      external: \(event.calendarItemExternalIdentifier ?? "nil")
                      item:     \(event.calendarItemIdentifier)
                      event:    \(event.eventIdentifier ?? "nil")
                    """)
                }
            } catch {
                fail("\(error)")
            }

        case "alarm-probe":
            // Stage 10 probe: can a block written through the device calendar
            // reach Google without the calendar's default notification?
            guard !options.targetID.isEmpty else { usage() }
            do {
                let calendar = try bridge.calendar(id: options.targetID)
                guard calendar.title == probeCalendarTitle else {
                    fail("alarm-probe only touches a calendar named \"\(probeCalendarTitle)\". This one is \"\(calendar.title)\".")
                }
                let today = Calendar.current.startOfDay(for: Date())
                let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: today)!
                // A probe left over from yesterday must still be found and removed.
                let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: today)!
                let dayAfter = Calendar.current.date(byAdding: .day, value: 2, to: today)!
                let clock = DateFormatter()
                clock.locale = Locale(identifier: "en_US_POSIX")
                clock.dateFormat = "yyyy-MM-dd HH:mm"

                func probeEvents() -> [EKEvent] {
                    bridge.store.refreshSourcesIfNecessary()
                    let predicate = bridge.store.predicateForEvents(withStart: yesterday, end: dayAfter, calendars: [calendar])
                    return bridge.store.events(matching: predicate)
                        .filter { ($0.title ?? "").hasPrefix(probeTitlePrefix) }
                        .sorted { $0.startDate < $1.startDate }
                }
                func describe(_ event: EKEvent) -> String {
                    let alarms = event.alarms ?? []
                    let list = alarms.map { alarm -> String in
                        if let date = alarm.absoluteDate { return "at \(clock.string(from: date))" }
                        return "\(Int(-alarm.relativeOffset / 60)) min before"
                    }
                    return "\(clock.string(from: event.startDate))  \(event.title ?? "")  alerts: \(alarms.isEmpty ? "none" : list.joined(separator: ", "))"
                }

                switch options.probeAction {
                case "check":
                    let events = probeEvents()
                    print("\(events.count) probe events in \"\(calendar.title)\"")
                    for event in events { print("  " + describe(event)) }

                case "remove":
                    let events = probeEvents()
                    for event in events { try bridge.store.remove(event, span: .thisEvent, commit: false) }
                    try bridge.store.commit()
                    print("Removed \(events.count) probe events.")

                default:
                    guard probeEvents().isEmpty else {
                        fail("probe events already exist. Run --check or --remove first.")
                    }
                    // With --soon the default alert, 10 minutes before, falls 5, 10 and 15 minutes from now:
                    // enough time for Google to send it back to this Mac first.
                    let nextMinute = Calendar.current.dateInterval(of: .minute, for: Date())!.end
                    let base = options.probeSoon ? nextMinute : tomorrow
                    let offsets = options.probeSoon ? [15, 20, 25] : [9 * 60, 9 * 60 + 30, 10 * 60]
                    let variants: [(String, Int, (EKEvent) -> Void)] = [
                        ("A, alerts untouched", offsets[0], { _ in }),
                        ("B, empty alert list", offsets[1], { $0.alarms = [] }),
                        ("C, one alert in the past", offsets[2], {
                            $0.alarms = [EKAlarm(absoluteDate: Date(timeIntervalSinceReferenceDate: -781_052_655))]
                        }),
                    ]
                    for (name, minute, adjust) in variants {
                        let event = EKEvent(eventStore: bridge.store)
                        event.calendar = calendar
                        event.title = "\(probeTitlePrefix) \(name)"
                        event.startDate = base.addingTimeInterval(Double(minute) * 60)
                        event.endDate = event.startDate.addingTimeInterval(20 * 60)
                        event.notes = "Stage 10 alert probe. Safe to delete."
                        adjust(event)
                        try bridge.store.save(event, span: .thisEvent, commit: false)
                    }
                    try bridge.store.commit()
                    print("Created 3 probe events in \"\(calendar.title)\":")
                    for event in probeEvents() { print("  " + describe(event)) }
                    if options.probeSoon {
                        let at = { (minute: Int) in clock.string(from: base.addingTimeInterval(Double(minute - 10) * 60)) }
                        print("If the calendar's default alert is 10 minutes, expect A at \(at(offsets[0])) and B at \(at(offsets[1])); C at \(at(offsets[2])) should stay silent.")
                    }
                    print("Wait 2 minutes, then open each one in Google Calendar in the browser and run --check.")
                }
            } catch {
                fail("\(error)")
            }

        case "watch":
            guard !options.sourceIDs.isEmpty, !options.targetID.isEmpty else { usage() }
            do {
                let target = try bridge.calendar(id: options.targetID)
                if options.writes && target.title != allowedTargetTitle {
                    fail("watch --write only writes to a calendar named \"\(allowedTargetTitle)\". This one is \"\(target.title)\".")
                }
                print("Target: \"\(target.title)\"")
            } catch {
                fail("\(error)")
            }
            let clock = DateFormatter()
            clock.locale = Locale(identifier: "en_US_POSIX")
            clock.dateFormat = "HH:mm:ss"
            let engine = SyncEngine(bridge: bridge, config: EngineConfig(
                sourceIDs: options.sourceIDs,
                targetID: options.targetID,
                blockTitle: options.title,
                days: options.days,
                timerMinutes: options.timerMinutes,
                writes: options.writes,
                schedulerIdentifier: "de.ahodge.holds-cli.sync"
            ))
            engine.onLog = { entry in
                print("\(clock.string(from: entry.date))  \(entry.text)")
                fflush(stdout)
            }
            engine.start()
            print("Watching. Press Ctrl+C to stop.")
            fflush(stdout)
            while true {
                try? await Task.sleep(nanoseconds: 3_600_000_000_000)
            }

        case "plan", "run":
            guard !options.sourceIDs.isEmpty, !options.targetID.isEmpty else { usage() }
            let writing = options.command == "run"

            let clock = DateFormatter()
            clock.locale = Locale(identifier: "en_US_POSIX")
            clock.dateFormat = "HH:mm:ss"
            print("Time: \(clock.string(from: Date()))")
            if options.refreshWait > 0 {
                bridge.refresh()
                print("Asked the system to refresh, waiting \(options.refreshWait) s")
                try? await Task.sleep(nanoseconds: UInt64(options.refreshWait) * 1_000_000_000)
            }

            let now = Date()
            let windowEnd = now.addingTimeInterval(Double(options.days) * 86_400)
            let settings = SyncSettings(
                blockTitle: options.title,
                visibleSourceIDs: Set(options.sourceIDs),
                windowStart: now,
                windowEnd: windowEnd
            )

            do {
                let snapshot = try bridge.snapshot(
                    sourceIDs: options.sourceIDs, targetID: options.targetID, from: now, to: windowEnd)

                if writing && snapshot.targetTitle != allowedTargetTitle {
                    fail("run only writes to a calendar named \"\(allowedTargetTitle)\". This one is \"\(snapshot.targetTitle)\".")
                }

                let ownBlocks = snapshot.target.filter { Marker(notes: $0.notes) != nil }.count
                print("Window: next \(options.days) days")
                print("Personal: \(snapshot.sources.count) events in \(options.sourceIDs.count) calendar(s)")
                print("Target: \"\(snapshot.targetTitle)\", \(snapshot.target.count) events, \(ownBlocks) of them Holds blocks")

                let plan = SyncPlanner.plan(
                    sources: snapshot.sources, target: snapshot.target, settings: settings,
                    allowMassDelete: options.allowMassDelete)
                printPlan(plan, snapshot: snapshot)

                guard writing else {
                    print("Dry run: nothing was written.")
                    return
                }
                guard !plan.isEmpty else { return }

                let result = try bridge.apply(
                    plan, snapshot: snapshot, targetID: options.targetID, blockTitle: options.title)
                print("Done: created \(result.created), deleted \(result.deleted), renamed \(result.renamed)")
                for line in result.skipped { print("  skipped: \(line)") }

                // Read the calendars again: a correct run leaves nothing to do.
                let after = try bridge.snapshot(
                    sourceIDs: options.sourceIDs, targetID: options.targetID, from: now, to: windowEnd)
                let second = SyncPlanner.plan(
                    sources: after.sources, target: after.target, settings: settings,
                    allowMassDelete: options.allowMassDelete)
                if second.isEmpty && second.heldBack == nil {
                    print("Check after writing: PASS, a second pass has nothing to do.")
                } else {
                    print("Check after writing: FAIL, a second pass would still change something:")
                    printPlan(second, snapshot: after)
                }
            } catch {
                fail("\(error)")
            }

        default:
            usage()
        }
    }
}
