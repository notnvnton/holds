import Foundation

/// Holds' OAuth client at Google, read from GoogleClient.plist in the app.
/// The file is not in the public repository (stage 10, decision (b)): a build
/// from GitHub has no file, so it has no Google sign-in and works without it.
public struct GoogleClientConfig: Equatable, Sendable {
    public static let resourceName = "GoogleClient"

    public let clientID: String
    /// The client ID turned around, Google's return address for iOS clients.
    public let redirectScheme: String

    public var redirectURI: String { redirectScheme + ":/oauthredirect" }

    /// Accepts only a client ID of Google's form and its exact reverse, so a
    /// broken or swapped file means no sign-in rather than a wrong one.
    public init?(clientID: String, reversedClientID: String) {
        let suffix = ".apps.googleusercontent.com"
        guard clientID.hasSuffix(suffix) else { return nil }
        let name = String(clientID.dropLast(suffix.count))
        guard !name.isEmpty,
              name.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") })
        else { return nil }
        guard reversedClientID == "com.googleusercontent.apps." + name else { return nil }
        self.clientID = clientID
        self.redirectScheme = reversedClientID
    }

    /// The file Google Cloud gives for an iOS client: CLIENT_ID and
    /// REVERSED_CLIENT_ID. Nothing else in it is read.
    public init?(plistData: Data) {
        guard let plist = try? PropertyListSerialization.propertyList(from: plistData, format: nil),
              let dictionary = plist as? [String: Any],
              let clientID = dictionary["CLIENT_ID"] as? String,
              let reversed = dictionary["REVERSED_CLIENT_ID"] as? String
        else { return nil }
        self.init(clientID: clientID, reversedClientID: reversed)
    }

    /// The client inside the app, or nil when the build has none.
    public static func bundled(in bundle: Bundle = .main) -> GoogleClientConfig? {
        guard let url = bundle.url(forResource: resourceName, withExtension: "plist"),
              let data = try? Data(contentsOf: url)
        else { return nil }
        return GoogleClientConfig(plistData: data)
    }
}

// The client ID is not a secret, but it stays out of logs and printouts.
extension GoogleClientConfig: CustomStringConvertible, CustomDebugStringConvertible {
    public var description: String { "GoogleClientConfig(hidden)" }
    public var debugDescription: String { description }
}
