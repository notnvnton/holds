import BackgroundTasks
import Foundation

/// Background sync on the iPhone (build G, decision 3 of 2026-11-18): iOS
/// wakes Holds now and then for about 30 seconds, and Holds runs one pass in
/// that time. New blocks go in at once; a plain deletion is only remembered
/// and happens in the next background pass that still wants it.
///
/// Needs two settings on the HoldsPhone target, set by hand in Xcode: the
/// Background Modes capability with "Background fetch", and this identifier
/// under "Permitted background task scheduler identifiers" in Info.
/// iOS decides when the task runs; Holds only asks for "not before 15 minutes".
@MainActor
enum BackgroundRefresh {
    static let identifier = "de.ahodge.holds.phone.refresh"

    /// Once, while the app launches. The handler runs on the main queue, so
    /// it can talk to the model directly.
    static func register(model: PhoneModel) {
        let registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) { task in
            MainActor.assumeIsolated { handle(task, model: model) }
        }
        if !registered {
            model.noteBackground("Background updates are not set up: the task could not be registered")
        }
    }

    /// Asks iOS for the next background run. nil when that worked, otherwise
    /// the reason, for the background log.
    static func schedule() -> String? {
        let request = BGAppRefreshTaskRequest(identifier: identifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        do {
            try BGTaskScheduler.shared.submit(request)
            return nil
        } catch {
            return "\(error)"
        }
    }

    /// The next run is asked for first, so a run cut short by iOS still
    /// leaves one waiting. The task is completed in one place only: when the
    /// pass ends, or ends early because iOS took the time back.
    private static func handle(_ task: BGTask, model: PhoneModel) {
        if let problem = schedule() {
            model.noteBackground("Couldn't ask iOS for the next background run: \(problem)")
        }
        let work = Task { @MainActor in
            await model.backgroundRefresh()
            task.setTaskCompleted(success: !Task.isCancelled)
        }
        task.expirationHandler = { @Sendable in
            work.cancel()
        }
    }
}
