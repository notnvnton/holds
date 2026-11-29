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
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data(("Error: " + message + "\n").utf8))
    exit(1)
}

func usage() -> Never {
    print("""
    holds-cli calendars
    holds-cli ids --source <id> [--days 14]
    holds-cli plan --source <id> [--source <id>] --target <id> [--days 14] [--title "Busy 🔒"] [--refresh 20]
    holds-cli run  --source <id> [--source <id>] --target <id> [--days 14] [--title "Busy 🔒"] [--allow-mass-delete]

    holds-cli watch --source <id> [--source <id>] --target <id> [--days 14] [--title "Busy 🔒"] [--interval 15] [--write]

    plan   shows what would change and writes nothing.
    run    makes the changes. Only a calendar named "\(allowedTargetTitle)" is accepted.
    watch  keeps running like the app will, until Ctrl+C. Without --write it only logs.
    ids    prints the identifiers of every event in one calendar, from yesterday on. Writes nothing.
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
