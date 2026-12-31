import Foundation

/// Address and API key of a Bambuddy server.
public struct BambuddyServer: Codable, Equatable, Sendable {
    public var url: URL
    public var apiKey: String

    public init(url: URL, apiKey: String) {
        self.url = url
        self.apiKey = apiKey
    }

    /// Accepts what people type: scheme and trailing path are optional.
    /// Without a scheme, IP addresses and names with a port use http, everything else https.
    public init?(address: String, apiKey: String) {
        var text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !key.isEmpty else { return nil }
        if !text.contains("://") {
            let host = text.split(separator: "/").first.map(String.init) ?? text
            let isLocal = host.contains(":") || host.allSatisfy { $0.isNumber || $0 == "." }
            text = (isLocal ? "http://" : "https://") + text
        }
        guard var parts = URLComponents(string: text),
              ["http", "https"].contains(parts.scheme?.lowercased() ?? ""),
              !(parts.host ?? "").isEmpty else { return nil }
        parts.path = ""
        parts.query = nil
        parts.fragment = nil
        guard let url = parts.url else { return nil }
        self.init(url: url, apiKey: key)
    }

    // MARK: - Storage

    private static let key = "bambuddyServer"

    /// The saved server. Kept in the keychain because of the API key.
    public static var saved: BambuddyServer? {
        get {
            SharedKeychain.data(forKey: key).flatMap { try? JSONDecoder().decode(BambuddyServer.self, from: $0) }
        }
        set {
            SharedKeychain.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: key)
        }
    }
}

/// Content of a QR code Bambuddy shows or prints.
public enum BambuddyQRCode: Equatable, Sendable {
    /// Shown after creating an API key: `bambuddy://config?v=1&url=…&key=…`
    case server(BambuddyServer)
    /// Spool label: `https://host/inventory?spool=42`
    case spool(Int)

    public init?(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parts = URLComponents(string: text) else { return nil }
        func value(_ name: String) -> String? {
            parts.queryItems?.first { $0.name == name }?.value
        }

        if parts.scheme?.lowercased() == "bambuddy" {
            guard parts.host == "config", value("v") == "1",
                  let url = value("url"), let key = value("key"),
                  let server = BambuddyServer(address: url, apiKey: key) else { return nil }
            self = .server(server)
            return
        }

        guard ["http", "https"].contains(parts.scheme?.lowercased() ?? ""),
              parts.path.hasSuffix("/inventory"),
              let id = value("spool").flatMap({ Int($0) }), id > 0 else { return nil }
        self = .spool(id)
    }
}
