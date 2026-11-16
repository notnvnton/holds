import AppKit
import CalendarBridge
import EventKit
import Foundation
import Observation
import ServiceManagement

struct CalendarInfo: Identifiable, Hashable {
    let id: String
    let title: String
    let account: String
    let isWritable: Bool
}

enum AccessState {
    case unknown, granted, denied
}

/// Holds the user's choices, keeps them in UserDefaults and runs one
/// SyncEngine built from them. Any change rebuilds the engine.
@Observable
@MainActor
final class AppModel {

    /// Until Holds replaces the n8n sync (stage 7), blocks are written only to
    /// a calendar with this name. Any other target runs as a dry run.
    static let testCalendarTitle = "Holds Test"
    static let timerChoices = [5, 15, 30, 60]
    static let daysAhead = 30

    private(set) var access: AccessState = .unknown
    private(set) var calendars: [CalendarInfo] = []
    private(set) var sourceIDs: Set<String>
    private(set) var targetID: String?
    private(set) var blockTitle: String
    private(set) var timerMinutes: Int
    private(set) var isPaused = false
    private(set) var launchAtLogin = false
    private(set) var setupMessage: String?
    private(set) var engine: SyncEngine?

    @ObservationIgnored private let bridge = CalendarBridge()
    @ObservationIgnored private let defaults = UserDefaults.standard
    @ObservationIgnored private var calendarObserver: NSObjectProtocol?

    private enum Keys {
        static let sources = "sourceCalendarIDs"
        static let target = "targetCalendarID"
        static let title = "blockTitle"
        static let timer = "timerMinutes"
    }

    init() {
        sourceIDs = Set(defaults.stringArray(forKey: Keys.sources) ?? [])
        targetID = defaults.string(forKey: Keys.target)
        blockTitle = defaults.string(forKey: Keys.title) ?? "Busy 🔒"
        let savedTimer = defaults.integer(forKey: Keys.timer)
        timerMinutes = Self.timerChoices.contains(savedTimer) ? savedTimer : 5
        launchAtLogin = SMAppService.mainApp.status == .enabled
        Task { await self.requestAccess() }
    }

    // MARK: State for the views

    var targetCalendar: CalendarInfo? {
        calendars.first { $0.id == targetID }
    }

    var isTestTarget: Bool {
        targetCalendar?.title == Self.testCalendarTitle
    }

    /// Selected personal calendars that exist on this Mac right now.
    var activeSourceIDs: [String] {
        calendars.map(\.id).filter { sourceIDs.contains($0) && $0 != targetID }
    }

    var isConfigured: Bool {
        access == .granted && targetCalendar != nil && !activeSourceIDs.isEmpty
    }

    var menuBarSymbol: String {
        guard isConfigured, let engine else { return "calendar.badge.exclamationmark" }
        if engine.isPaused { return "pause.circle" }
        if engine.lastError != nil || engine.heldBackDeletes != nil { return "calendar.badge.exclamationmark" }
        return "calendar.badge.checkmark"
    }

    // MARK: Access

    func requestAccess() async {
        let granted = await bridge.requestAccess()
        access = granted ? .granted : .denied
        guard granted else {
            stopEngine()
            return
        }
        if calendarObserver == nil {
            calendarObserver = NotificationCenter.default.addObserver(
                forName: .EKEventStoreChanged, object: bridge.store, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.reloadCalendars() }
            }
        }
        reloadCalendars()
        restartEngine()
    }

    func openPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") {
            NSWorkspace.shared.open(url)
        }
    }

    private func reloadCalendars() {
        calendars = bridge.calendars().map {
            CalendarInfo(
                id: $0.calendarIdentifier,
                title: $0.title,
                account: $0.source.title,
                isWritable: $0.allowsContentModifications
            )
        }
    }

    // MARK: Settings

    func setTarget(_ id: String?) {
        targetID = id
        if let id { sourceIDs.remove(id) }
        save()
        restartEngine()
    }

    func setSource(_ id: String, on: Bool) {
        if on { sourceIDs.insert(id) } else { sourceIDs.remove(id) }
        save()
        restartEngine()
    }

    func setBlockTitle(_ title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != blockTitle else { return }
        blockTitle = trimmed
        save()
        restartEngine()
    }

    func setTimer(_ minutes: Int) {
        guard Self.timerChoices.contains(minutes), minutes != timerMinutes else { return }
        timerMinutes = minutes
        save()
        restartEngine()
    }

    func setPaused(_ paused: Bool) {
        isPaused = paused
        engine?.setPaused(paused)
    }

    func setLaunchAtLogin(_ on: Bool) {
        do {
            if on {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            setupMessage = nil
        } catch {
            setupMessage = "Couldn't change Open at login: \(error.localizedDescription)"
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    private func save() {
        defaults.set(Array(sourceIDs), forKey: Keys.sources)
        defaults.set(targetID, forKey: Keys.target)
        defaults.set(blockTitle, forKey: Keys.title)
        defaults.set(timerMinutes, forKey: Keys.timer)
    }

    // MARK: Engine

    private func restartEngine() {
        stopEngine()
        guard isConfigured, let targetID else { return }

        let config = EngineConfig(
            sourceIDs: activeSourceIDs,
            visibleSourceIDs: calendars.map(\.id).filter { $0 != targetID },
            targetID: targetID,
            blockTitle: blockTitle,
            days: Self.daysAhead,
            timerMinutes: timerMinutes,
            writes: isTestTarget
        )
        let newEngine = SyncEngine(bridge: bridge, config: config)
        newEngine.start()
        if isPaused { newEngine.setPaused(true) }
        engine = newEngine
    }

    private func stopEngine() {
        engine?.stop()
        engine = nil
    }
}
