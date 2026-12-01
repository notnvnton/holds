import AuthenticationServices
import Foundation

/// Opens Google's page in the system's own sign-in window
/// (ASWebAuthenticationSession, stage 10 rule 4). Holds never sees the
/// password. Only the session that opened the window gets the answer back.
/// The callback type needs macOS 14.4 and iOS 17.4; Holds needs 14.6 and 17.6.
@available(macOS 14.4, iOS 17.4, *)
@MainActor
public final class WebSignIn: NSObject, ASWebAuthenticationPresentationContextProviding {
    private let anchor: () -> ASPresentationAnchor
    private var session: ASWebAuthenticationSession?

    /// The window the sign-in sheet belongs to.
    public init(anchor: @escaping () -> ASPresentationAnchor) {
        self.anchor = anchor
    }

    /// The address Google sends the person back to, or an error. Closing the
    /// window is `GoogleError.cancelled`.
    public func run(url: URL, callbackScheme: String) async throws -> URL {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<URL, Error>) in
            // The answer goes back once (review, 4): if the window fails to
            // open and the system still calls back, the second answer is dropped.
            let once = ResumeOnce()
            let session = ASWebAuthenticationSession(url: url, callback: .customScheme(callbackScheme)) { [weak self] callback, error in
                Task { @MainActor in self?.session = nil }
                guard once.claim() else { return }
                if let callback {
                    continuation.resume(returning: callback)
                } else if let error = error as? ASWebAuthenticationSessionError, error.code == .canceledLogin {
                    continuation.resume(throwing: GoogleError.cancelled)
                } else {
                    continuation.resume(throwing: GoogleError.windowFailed)
                }
            }
            // The system's usual sign-in: Google may remember the person in
            // the browser, as in the mockup (the system asks first).
            session.prefersEphemeralWebBrowserSession = false
            session.presentationContextProvider = self
            self.session = session
            if !session.start() {
                self.session = nil
                if once.claim() { continuation.resume(throwing: GoogleError.windowFailed) }
            }
        }
    }

    public nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated { anchor() }
    }
}

/// True for the first caller only, from any thread.
final class ResumeOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false

    func claim() -> Bool {
        lock.withLock {
            if done { return false }
            done = true
            return true
        }
    }
}
