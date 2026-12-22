import Foundation
import Network
import Observation

/// Whether this device has a way to the network at all. The system reports
/// changes itself, so nothing is polled and nothing is sent.
@MainActor
@Observable
public final class Connection {
    public private(set) var isOffline = false
    /// Called once the network is back after "offline" was on screen.
    @ObservationIgnored public var onReturn: (() -> Void)?
    @ObservationIgnored private var monitor: NWPathMonitor?
    @ObservationIgnored private var waiting: Task<Void, Never>?

    /// Waking up or changing Wi-Fi drops the network for a moment: not worth
    /// a word on screen.
    private static let patience: Duration = .seconds(2)

    public init() {}

    public func start() {
        guard monitor == nil else { return }
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            // "Requires connection" may still come up by itself, for example
            // through a VPN on demand: only no way at all counts as offline.
            let gone = path.status == .unsatisfied
            Task { @MainActor [weak self] in self?.networkChanged(gone: gone) }
        }
        monitor.start(queue: DispatchQueue(label: "de.ahodge.holds.connection", qos: .utility))
        self.monitor = monitor
    }

    private func networkChanged(gone: Bool) {
        waiting?.cancel()
        waiting = nil
        guard gone != isOffline else { return }
        guard gone else {
            isOffline = false
            onReturn?()
            return
        }
        waiting = Task { [weak self] in
            try? await Task.sleep(for: Self.patience)
            guard !Task.isCancelled, let self else { return }
            isOffline = true
            waiting = nil
        }
    }
}
