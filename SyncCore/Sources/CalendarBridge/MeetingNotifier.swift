import Foundation
import SyncCore
import UserNotifications

/// Hands the notifications about work meetings to the system and takes the
/// taps on them. Made while the app launches: the system gives the tap that
/// started the app only to a delegate set by then.
@MainActor
public final class MeetingNotifier: NSObject {
    public enum Access: Sendable { case notAsked, allowed, refused }

    /// How many are set and what the last change did. Numbers only.
    public struct Result: Equatable, Sendable {
        public let scheduled: Int
        public let added: Int
        public let removed: Int
        public let failed: Int
    }

    /// A tap: the meeting's id at Google and its start.
    public var onOpen: ((String, Date) -> Void)? {
        didSet {
            guard let held = heldTap, let onOpen else { return }
            heldTap = nil
            onOpen(held.eventID, held.start)
        }
    }
    public var onResult: ((Result) -> Void)?

    private let center = UNUserNotificationCenter.current()
    /// A tap that came before the app was ready for it.
    private var heldTap: (eventID: String, start: Date)?
    private var work: Task<Void, Never>?
    /// The last request wins: an older one still waiting gives way.
    private var turn = 0
    private var isCleared = false

    public override init() {
        super.init()
        center.delegate = self
    }

    // MARK: Permission

    public func access() async -> Access {
        switch await center.notificationSettings().authorizationStatus {
        case .notDetermined: return .notAsked
        case .denied: return .refused
        default: return .allowed
        }
    }

    /// The system asks once; after a no it only answers no.
    public func ask() async {
        _ = try? await center.requestAuthorization(options: [.alert, .sound])
    }

    // MARK: Scheduling

    /// Makes the waiting notifications match `alerts`.
    public func show(_ alerts: [MeetingAlert]) {
        isCleared = false
        inTurn { notifier, turn in await notifier.apply(alerts, turn: turn) }
    }

    /// Takes every notification of Holds away, also those already shown.
    public func clear() {
        guard !isCleared else { return }
        isCleared = true
        inTurn { notifier, _ in
            notifier.center.removeAllPendingNotificationRequests()
            notifier.center.removeAllDeliveredNotifications()
        }
    }

    /// Returns once nothing is being changed: iOS may stop a background run
    /// as soon as the app says it is done.
    public func settle() async {
        await work?.value
    }

    /// One change at a time, in the order asked for.
    private func inTurn(_ change: @escaping @MainActor (MeetingNotifier, Int) async -> Void) {
        turn += 1
        let mine = turn
        let before = work
        work = Task { [weak self] in
            await before?.value
            guard let self, mine == self.turn else { return }
            await change(self, mine)
        }
    }

    private func apply(_ alerts: [MeetingAlert], turn mine: Int) async {
        guard await access() == .allowed else { return }
        let requests = await center.pendingNotificationRequests()
        guard mine == turn else { return }
        let changes = MeetingAlerts.changes(waiting: requests.map(Self.alert), wanted: alerts)
        guard !changes.remove.isEmpty || !changes.add.isEmpty else { return }
        // First, so the new ones find room under the system's limit.
        if !changes.remove.isEmpty { center.removePendingNotificationRequests(withIdentifiers: changes.remove) }
        var added = 0
        var failed = 0
        for alert in changes.add {
            guard mine == turn else { return }
            do {
                try await center.add(Self.request(alert))
                added += 1
            } catch {
                failed += 1
            }
        }
        onResult?(Result(scheduled: alerts.count - failed, added: added, removed: changes.remove.count, failed: failed))
    }

    private enum Info {
        static let event = "event"
        static let start = "start"
        static let fireAt = "fireAt"
    }

    private static func request(_ alert: MeetingAlert) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = alert.title
        content.body = alert.text
        content.sound = .default
        content.userInfo = [Info.event: alert.eventID, Info.start: alert.start.timeIntervalSinceReferenceDate,
                            Info.fireAt: alert.fireAt.timeIntervalSinceReferenceDate]
        // With its time zone the moment stays the same on a trip.
        let calendar = Calendar(identifier: .gregorian)
        let when = calendar.dateComponents([.calendar, .timeZone, .year, .month, .day, .hour, .minute, .second],
                                           from: alert.fireAt)
        return UNNotificationRequest(identifier: alert.id, content: content,
                                     trigger: UNCalendarNotificationTrigger(dateMatching: when, repeats: false))
    }

    /// What the system holds, in Holds' words. One it can't read back differs
    /// from every wanted one and is written again or removed.
    private static func alert(_ request: UNNotificationRequest) -> MeetingAlert {
        let info = request.content.userInfo
        func date(_ key: String) -> Date {
            (info[key] as? Double).map(Date.init(timeIntervalSinceReferenceDate:)) ?? .distantPast
        }
        return MeetingAlert(id: request.identifier, eventID: info[Info.event] as? String ?? "",
                            title: request.content.title, text: request.content.body,
                            start: date(Info.start), fireAt: date(Info.fireAt))
    }

    private func opened(_ eventID: String, _ start: Date) {
        if let onOpen { onOpen(eventID, start) } else { heldTap = (eventID, start) }
    }
}

extension MeetingNotifier: UNUserNotificationCenterDelegate {
    /// Also while Holds is on screen: the person may be looking at another day.
    nonisolated public func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound])
    }

    nonisolated public func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let info = response.notification.request.content.userInfo
        if response.actionIdentifier == UNNotificationDefaultActionIdentifier,
           let eventID = info["event"] as? String, let start = info["start"] as? Double {
            let date = Date(timeIntervalSinceReferenceDate: start)
            Task { @MainActor [weak self] in self?.opened(eventID, date) }
        }
        completionHandler()
    }
}
