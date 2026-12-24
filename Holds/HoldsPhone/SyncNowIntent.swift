import AppIntents
import Foundation
import SyncCore

/// Stage 5, trial build: the "Sync Holds" action for Shortcuts. Meant for a
/// personal automation "When Calendar is closed, run immediately", so blocks
/// follow personal plans without opening Holds (checked on Fable 2026-11-26).
///
/// The action runs in the app's own process, without a screen, and has about
/// 30 seconds. So, like a background run, it never waits 20 seconds to
/// confirm a deletion: deletions wait for the next run. While the iPhone is
/// locked it skips the pass for now, until the log shows that the calendars
/// read completely then. Everything goes into the background log.
nonisolated struct SyncNowIntent: AppIntent {
    static var title: LocalizedStringResource { "Sync Holds" }

    static var description: IntentDescription {
        IntentDescription("Blocks your work calendar for new and changed personal plans, without opening Holds.")
    }

    /// Holds stays off screen.
    static var openAppWhenRun: Bool { false }

    /// Silent (build 6B). From 5F2 to 6A it said what the pass did, and the
    /// automation that runs it each time Calendar closes then showed
    /// "Holds is in sync." with a Done button every time (Anton, 2026-11-28
    /// 09:13: "a popup like this will annoy people"). The spoken answer moved to
    /// `SyncAloudIntent`, which only the Siri phrase runs. The type keeps its
    /// name, so shortcuts already made with it stay as they are.
    @MainActor
    func perform() async throws -> some IntentResult {
        _ = await PhoneModel.shared.syncFromShortcut()
        return .result()
    }
}

/// Build 6B: the same pass for "Hey Siri, sync Holds", answered aloud
/// ("Holds is in sync.", "Blocked 1 new plan."), as since build 5F2. Kept
/// apart from "Sync Holds" so automations stay silent.
nonisolated struct SyncAloudIntent: AppIntent {
    static var title: LocalizedStringResource { "Sync Holds and tell me" }

    static var description: IntentDescription {
        // No "Siri" in a description: App Store Connect turns the build
        // away with ITMS-90626 (build T1, 2026-11-28).
        IntentDescription("Blocks your work calendar for new and changed personal plans, then tells you what changed. For automations, use Sync Holds: it works silently.")
    }

    static var openAppWhenRun: Bool { false }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let reply = await PhoneModel.shared.syncFromShortcut()
        return .result(dialog: "\(reply)")
    }
}

/// A personal calendar a plan can go to, for the "Add plan" action. The id is
/// the key of the source: a calendar's own id can change after a full sync,
/// and a shortcut has to keep finding it.
nonisolated struct PlanCalendarEntity: AppEntity {
    let id: String
    let title: String
    let account: String

    static var typeDisplayRepresentation: TypeDisplayRepresentation { "Calendar" }
    static var defaultQuery: PlanCalendarQuery { PlanCalendarQuery() }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(title)", subtitle: "\(account)")
    }
}

nonisolated struct PlanCalendarQuery: EntityQuery {
    @MainActor
    func entities(for identifiers: [String]) async throws -> [PlanCalendarEntity] {
        identifiers.map { PhoneModel.shared.shortcutCalendar(key: $0) }
    }

    @MainActor
    func suggestedEntities() async throws -> [PlanCalendarEntity] {
        PhoneModel.shared.shortcutCalendars()
    }
}

/// Stage 5, build 5C: "Add plan" for Shortcuts and Siri (decision 4 of
/// 2026-11-26). Writes a personal plan without opening Holds, then runs one
/// pass so the block follows at once. Siri asks for the name; a time said
/// with it ("Lunch with Max tomorrow at 1 PM") is the start, otherwise Siri
/// asks for the start too (build 5D). The length is an hour unless a
/// shortcut sets it.
nonisolated struct AddPlanIntent: AppIntent {
    static var title: LocalizedStringResource { "Add plan" }

    static var description: IntentDescription {
        IntentDescription("Adds a personal plan and blocks that time in your work calendar, without opening Holds.")
    }

    static var openAppWhenRun: Bool { false }

    /// The calendars are readable only once the iPhone is unlocked, so iOS
    /// asks to unlock first when the action starts from the Lock Screen.
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }

    @Parameter(title: "Title", requestValueDialog: "What's the plan?")
    var name: String

    /// Optional, so a time said with the name is enough (build 5D).
    @Parameter(title: "Starts", requestValueDialog: "When does it start?")
    var start: Date?

    @Parameter(title: "Minutes", default: 60)
    var minutes: Int

    /// Empty: the calendar new plans go to. Set in a shortcut: this one, for
    /// that shortcut only.
    @Parameter(title: "Calendar")
    var calendar: PlanCalendarEntity?

    static var parameterSummary: some ParameterSummary {
        Summary("Add \(\.$name) at \(\.$start) for \(\.$minutes) minutes") {
            \.$calendar
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        // A day Siri already took into the start leaves the name too (build 5F).
        let parts = PlanPhrase.split(name, startingOn: start)
        guard !parts.title.isEmpty else {
            throw $name.needsValueError("What's the plan?")
        }
        guard let when = start ?? parts.start else {
            throw $start.needsValueError("When does it start?")
        }
        let model = PhoneModel.shared
        var key = calendar?.id
        if key == nil, model.shortcutHasToAsk() {
            do {
                let picked = try await $calendar.requestDisambiguation(
                    among: model.shortcutCalendars(), dialog: "Where should new plans go?")
                model.chooseNewPlans(key: picked.id)
                key = picked.id
            } catch {
                // Nobody there to answer, or cancelled: no plan in a guessed calendar.
                model.noteBackground("Add plan: the question about the calendar got no answer")
                return .result(dialog: "\(NewPlanText.openToChoose)")
            }
        }
        let reply = await model.addPlanFromShortcut(title: parts.title, start: when, minutes: minutes, calendarKey: key)
        return .result(dialog: "\(reply)")
    }
}

/// Makes the actions show up in Shortcuts and Siri on their own.
nonisolated struct HoldsShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        // The spoken one (build 6B); "Sync Holds" itself stays silent for automations.
        AppShortcut(
            intent: SyncAloudIntent(),
            phrases: ["Sync \(.applicationName)"],
            shortTitle: "Sync Holds",
            systemImageName: "arrow.triangle.2.circlepath"
        )
        AppShortcut(
            intent: AddPlanIntent(),
            // Siri asked "Holds or Notes?" on "Add plan in Holds" while "Sync
            // Holds" ran without asking (2026-11-27). "Block time" and "New
            // plan" are tried as wording only Holds offers (build 5F2).
            phrases: [
                "Add plan in \(.applicationName)",
                "Add a plan to \(.applicationName)",
                "Add a plan in \(.applicationName)",
                "Block time in \(.applicationName)",
                "New plan in \(.applicationName)"
            ],
            shortTitle: "Add plan",
            systemImageName: "plus.circle"
        )
    }
}
