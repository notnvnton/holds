import Foundation

/// How many days ahead Holds blocks time, on every device (decision
/// 2026-11-24: 30 days). One number for the Mac and the iPhone.
public enum SyncWindow {
    public static let daysAhead = 30
}

/// A video call link found in an event: the service and the address.
/// Calendars keep it in different places (the URL field, the location, the
/// notes), so all of them are searched, in that order.
public struct CallLink: Equatable, Sendable {
    /// "Google Meet", "Zoom", "Microsoft Teams" or "Webex".
    public let service: String
    public let url: URL

    /// The address as shown under the service name, without "https://".
    public var displayText: String {
        var text = url.absoluteString
        for prefix in ["https://", "http://"] where text.hasPrefix(prefix) {
            text.removeFirst(prefix.count)
        }
        return text
    }

    public init(service: String, url: URL) {
        self.service = service
        self.url = url
    }

    /// Host endings of the services Holds recognises, with their names.
    private static let services: [(host: String, name: String)] = [
        ("meet.google.com", "Google Meet"),
        ("zoom.us", "Zoom"),
        ("teams.microsoft.com", "Microsoft Teams"),
        ("teams.live.com", "Microsoft Teams"),
        ("webex.com", "Webex"),
    ]

    /// The first call link in these texts, in the order given. nil if none.
    public static func find(in texts: [String?]) -> CallLink? {
        for text in texts.compactMap({ $0 }) where !text.isEmpty {
            if let link = first(in: text) { return link }
        }
        return nil
    }

    private static func first(in text: String) -> CallLink? {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else {
            return nil
        }
        let range = NSRange(text.startIndex..., in: text)
        for match in detector.matches(in: text, options: [], range: range) {
            guard let url = match.url, let host = url.host?.lowercased() else { continue }
            if let service = services.first(where: { host == $0.host || host.hasSuffix("." + $0.host) }) {
                return CallLink(service: service.name, url: url)
            }
        }
        return nil
    }
}
