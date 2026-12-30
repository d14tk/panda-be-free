import Foundation
import PandaModels

public enum BambuddyError: LocalizedError, Equatable {
    case unauthorized
    case forbidden
    case notFound
    /// The request contradicts the current state, e.g. the spool is already in another slot.
    case conflict(String)
    case server(Int, String)
    case invalidResponse
    case unreachable(String)

    public var errorDescription: String? {
        switch self {
        case .unauthorized: String(localized: "The API key was rejected.", bundle: .main)
        case .forbidden: String(localized: "The API key has no permission for this.", bundle: .main)
        case .notFound: String(localized: "Not found on the server.", bundle: .main)
        case let .conflict(message): message
        case let .server(code, message): "\(message) (\(code))"
        case .invalidResponse: String(localized: "This is not the response of a Bambuddy server.", bundle: .main)
        case let .unreachable(message): message
        }
    }
}

/// REST client for the inventory of a Bambuddy server.
public struct BambuddyClient: Sendable {
    public typealias Transport = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    private let server: BambuddyServer
    private let transport: Transport

    public init(
        server: BambuddyServer,
        transport: @escaping Transport = { try await URLSession.shared.data(for: $0) }
    ) {
        self.server = server
        self.transport = transport
    }

    // MARK: - Spools

    public func spools(includeArchived: Bool = false) async throws -> [BambuddySpool] {
        try await get("inventory/spools", query: ["include_archived": String(includeArchived)])
    }

    public func spool(id: Int) async throws -> BambuddySpool {
        try await get("inventory/spools/\(id)")
    }

    public func createSpool(_ draft: BambuddySpoolDraft) async throws -> BambuddySpool {
        try await send("POST", "inventory/spools", body: draft.allValues)
    }

    /// Only sends what was changed, so fields the app doesn't know stay untouched.
    public func updateSpool(id: Int, from original: BambuddySpoolDraft, to draft: BambuddySpoolDraft) async throws -> BambuddySpool {
        let changes = draft.changes(from: original)
        guard !changes.isEmpty else { return try await spool(id: id) }
        return try await send("PATCH", "inventory/spools/\(id)", body: changes)
    }

    public func archiveSpool(id: Int) async throws {
        try await request("POST", "inventory/spools/\(id)/archive")
    }

    public func restoreSpool(id: Int) async throws {
        try await request("POST", "inventory/spools/\(id)/restore")
    }

    public func deleteSpool(id: Int) async throws {
        try await request("DELETE", "inventory/spools/\(id)")
    }

    public func usage(spoolID: Int) async throws -> [BambuddySpoolUsage] {
        try await get("inventory/spools/\(spoolID)/usage", query: ["limit": "20"])
    }

    public func locations() async throws -> [BambuddyLocation] {
        try await get("inventory/locations")
    }

    // MARK: - AMS

    public func assignments() async throws -> [BambuddyAssignment] {
        try await get("inventory/assignments")
    }

    /// - Parameter move: Take the spool out of the slot it is currently assigned to.
    public func assign(spoolID: Int, printerID: Int, slot: BambuddySlot, move: Bool) async throws -> BambuddyAssignment {
        try await send("POST", "inventory/assignments", body: [
            "spool_id": .int(spoolID),
            "printer_id": .int(printerID),
            "ams_id": .int(slot.amsId),
            "tray_id": .int(slot.trayId),
            "move": .bool(move),
        ])
    }

    public func unassign(_ assignment: BambuddyAssignment) async throws {
        try await request("DELETE", "inventory/assignments/\(assignment.printerId)/\(assignment.amsId)/\(assignment.trayId)")
    }

    public func printers() async throws -> [BambuddyPrinter] {
        try await get("printers/")
    }

    public func status(printerID: Int) async throws -> BambuddyPrinterStatus {
        try await get("printers/\(printerID)/status")
    }

    // MARK: - Requests

    private func get<T: Decodable>(_ path: String, query: [String: String] = [:]) async throws -> T {
        try await decode(request("GET", path, query: query))
    }

    private func send<T: Decodable>(_ method: String, _ path: String, body: [String: BambuddyValue]) async throws -> T {
        try await decode(request(method, path, body: body))
    }

    private func decode<T: Decodable>(_ data: Data) throws -> T {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw BambuddyError.invalidResponse
        }
    }

    @discardableResult
    private func request(
        _ method: String,
        _ path: String,
        query: [String: String] = [:],
        body: [String: BambuddyValue]? = nil
    ) async throws -> Data {
        var url = server.url.appending(path: "api/v1/\(path)")
        if !query.isEmpty {
            url.append(queryItems: query.map { URLQueryItem(name: $0.key, value: $0.value) })
        }
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.httpMethod = method
        request.setValue(server.apiKey, forHTTPHeaderField: "X-API-Key")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(body)
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await transport(request)
        } catch let error as CancellationError {
            throw error
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw BambuddyError.unreachable(error.localizedDescription)
        }

        guard let status = (response as? HTTPURLResponse)?.statusCode else { throw BambuddyError.invalidResponse }
        switch status {
        case 200..<300: return data
        case 401: throw BambuddyError.unauthorized
        case 403: throw BambuddyError.forbidden
        case 404: throw BambuddyError.notFound
        case 409: throw BambuddyError.conflict(Self.message(from: data) ?? HTTPURLResponse.localizedString(forStatusCode: status))
        default: throw BambuddyError.server(status, Self.message(from: data) ?? HTTPURLResponse.localizedString(forStatusCode: status))
        }
    }

    /// `detail` is a text, an object with a message, or a list of validation errors.
    static func message(from data: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        switch object["detail"] {
        case let text as String:
            return text
        case let detail as [String: Any]:
            return detail["message"] as? String ?? detail["code"] as? String
        case let list as [[String: Any]]:
            let messages = list.compactMap { $0["msg"] as? String }
            return messages.isEmpty ? nil : messages.joined(separator: "\n")
        default:
            return nil
        }
    }
}
