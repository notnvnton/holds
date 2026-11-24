import EventKit
import EventKitUI
import SwiftUI
import SyncCore
import UIKit

/// What a tap or the long-press menu asks for on one event.
enum EventAction: Equatable {
    case showDetails
    case edit
    case moveLater(minutes: Int)
    case delete
}

/// One line of the long-press menu. A line without an action is a note.
struct EventMenuEntry: Identifiable {
    let id: String
    let title: String
    let systemImage: String?
    let action: EventAction?
    var isDestructive = false
}

/// The long-press menu, with the same lines and words as on the Mac
/// (approved mockup "iPhone v2 · Event menu on long press", 2026-11-24).
/// Holds moves and deletes only plans it may change; work meetings are
/// edited in the system's own editor, never by Holds.
enum EventMenu {
    static func groups(for item: DayItem) -> [[EventMenuEntry]] {
        var first: [EventMenuEntry] = []
        if item.ref != nil {
            first.append(EventMenuEntry(id: "details", title: "Show details", systemImage: "info.circle",
                                        action: .showDetails))
        }
        if item.move != nil {
            first.append(EventMenuEntry(id: "edit", title: "Edit…", systemImage: "pencil", action: .edit))
            return [
                first,
                [15, 30, 60].map { minutes in
                    EventMenuEntry(id: "later\(minutes)",
                                   title: minutes == 60 ? "Move 1 hour later" : "Move \(minutes) minutes later",
                                   systemImage: "clock", action: .moveLater(minutes: minutes))
                },
                [EventMenuEntry(id: "delete", title: "Delete", systemImage: "trash", action: .delete,
                                isDestructive: true)],
            ]
        }
        if item.kind == .work {
            if item.ref != nil {
                first.append(EventMenuEntry(id: "edit", title: "Edit in work calendar", systemImage: "calendar",
                                            action: .edit))
            }
            return [first]
        }
        if !item.isAllDay {
            return [first, [EventMenuEntry(id: "note", title: "Holds can't move this plan", systemImage: nil,
                                           action: nil)]]
        }
        return [first]
    }

    /// The same lines as a UIKit menu, for the day grid.
    static func uiMenu(for item: DayItem, perform: @escaping (EventAction) -> Void) -> UIMenu {
        let sections = groups(for: item).map { group in
            UIMenu(options: .displayInline, children: group.map { entry in
                let image = entry.systemImage.flatMap { UIImage(systemName: $0) }
                guard let action = entry.action else {
                    return UIAction(title: entry.title, image: image, attributes: .disabled) { _ in }
                }
                return UIAction(title: entry.title, image: image,
                                attributes: entry.isDestructive ? .destructive : []) { _ in perform(action) }
            })
        }
        return UIMenu(children: sections)
    }
}

/// The same lines as a SwiftUI menu, for the list under Month.
struct EventMenuItems: View {
    let item: DayItem
    let perform: (EventAction) -> Void

    var body: some View {
        let groups = EventMenu.groups(for: item)
        ForEach(Array(groups.enumerated()), id: \.offset) { _, group in
            Section {
                ForEach(group) { entry in
                    if let action = entry.action {
                        Button(role: entry.isDestructive ? .destructive : nil) {
                            perform(action)
                        } label: {
                            if let image = entry.systemImage {
                                Label(entry.title, systemImage: image)
                            } else {
                                Text(entry.title)
                            }
                        }
                    } else {
                        Text(entry.title)
                    }
                }
            }
        }
    }
}

/// The system's event screens: details with Edit, and the editor. Shown from
/// the top of the app, so the grid and the Month list share one path.
@MainActor
enum SystemEventScreens {
    private static let delegate = Delegate()

    /// Inside a navigation controller: alone it shows no Done button.
    static func showDetails(_ event: EKEvent) {
        let details = EKEventViewController()
        details.event = event
        details.allowsEditing = true
        details.delegate = delegate
        present(UINavigationController(rootViewController: details))
    }

    static func edit(_ event: EKEvent, store: EKEventStore) {
        let editor = EKEventEditViewController()
        editor.eventStore = store
        editor.event = event
        editor.editViewDelegate = delegate
        present(editor)
    }

    private static func present(_ controller: UIViewController) {
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
        // One screen at a time: the second tap of a double tap, or a tap
        // while a screen is still opening, does nothing.
        guard let root = scene?.keyWindow?.rootViewController, root.presentedViewController == nil else { return }
        root.present(controller, animated: true)
    }

    private final class Delegate: NSObject, EKEventViewDelegate, EKEventEditViewDelegate {
        func eventViewController(_ controller: EKEventViewController, didCompleteWith action: EKEventViewAction) {
            controller.dismiss(animated: true)
        }

        func eventEditViewController(_ controller: EKEventEditViewController,
                                     didCompleteWith action: EKEventEditViewAction) {
            controller.dismiss(animated: true)
        }
    }
}
