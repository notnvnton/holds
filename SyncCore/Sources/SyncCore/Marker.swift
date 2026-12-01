import Foundation

/// The label that makes an event a Holds block. It lives in the event notes,
/// because notes survived every server we tested and the url field did not.
///
/// Example notes:
///
///     Placed by Holds
///     holds:v1:home:3fa9c1
///
/// `sourceID` says which personal calendar the block came from. `nonce` is a
/// random token written at creation, the same on every device, used to pick
/// the same survivor everywhere when two devices create the same block.
public struct Marker: Equatable, Sendable {
    public static let prefix = "holds:v1:"
    public static let humanLine = "Placed by Holds"
    /// Characters that end the marker code besides white space (build 10A.3a).
    static let stops: Set<Character> = ["<", "&", "\"", "'"]

    public let sourceID: String
    public let nonce: String

    public init(sourceID: String, nonce: String) {
        self.sourceID = sourceID
        self.nonce = nonce
    }

    public var notes: String {
        "\(Marker.humanLine)\n\(Marker.prefix)\(sourceID):\(nonce)"
    }

    /// Build 6R (audit 2026-11-30): the marker only where Holds could have
    /// put it. Holds writes blocks as single events without guests, but a
    /// meeting's notes belong to its organizer, and colleagues can read a
    /// block's marker and copy it into an invitation. Such a meeting is never
    /// treated as a block: it is not deleted, renamed or counted as one.
    public static func ofBlock(notes: String?, hasAttendees: Bool, isRecurring: Bool) -> Marker? {
        guard !hasAttendees, !isRecurring else { return nil }
        return Marker(notes: notes)
    }

    /// Finds the marker anywhere in the notes. Servers may add their own text
    /// before or after it. Build 10A.3a: Google may return the notes as HTML
    /// ("…:3fa9c1<br>" or "&nbsp;"), so the code also ends at "<", "&" or a quote.
    public init?(notes: String?) {
        guard let notes, let range = notes.range(of: Marker.prefix) else { return nil }
        let token = notes[range.upperBound...].prefix(while: { !$0.isWhitespace && !Marker.stops.contains($0) })
        let parts = token.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else { return nil }
        self.sourceID = String(parts[0])
        self.nonce = String(parts[1])
    }
}
