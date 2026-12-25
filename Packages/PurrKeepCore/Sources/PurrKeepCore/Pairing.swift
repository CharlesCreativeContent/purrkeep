import Foundation

/// How to reach a computer running the helper. Comes from the QR code that it shows.
public struct Pairing: Codable, Equatable, Sendable {
    public let name: String
    public let hosts: [String]
    public let port: Int
    public let token: String
    /// SHA-256 of the helper's TLS certificate. The app talks to nothing else.
    public let fingerprint: String

    /// Parses `purrkeep://pair?n=NAME&h=HOST,HOST&p=PORT&t=TOKEN&f=FINGERPRINT`.
    public init?(url: URL) {
        guard url.scheme?.lowercased() == "purrkeep", url.host == "pair",
              let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return nil }
        func value(_ name: String) -> String { query.first { $0.name == name }?.value ?? "" }
        hosts = value("h").split(separator: ",").map(String.init)
        token = value("t")
        fingerprint = value("f").lowercased()
        name = value("n").isEmpty ? "Computer" : value("n")
        guard let port = Int(value("p")), (1...65535).contains(port) else { return nil }
        self.port = port
        guard !hosts.isEmpty, !token.isEmpty, fingerprint.count == 64,
              fingerprint.allSatisfy(\.isHexDigit) else { return nil }
    }
}
