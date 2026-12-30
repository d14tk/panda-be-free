import Foundation
import Networking
import PandaLogger
import PandaModels

/// Connection to the Bambuddy server, shared by all of its views.
@MainActor
@Observable
final class BambuddySession {
    private(set) var server: BambuddyServer?
    private(set) var printers: [BambuddyPrinter] = []

    private let makeClient: (BambuddyServer) -> BambuddyClient

    init(
        server: BambuddyServer? = BambuddyServer.saved,
        makeClient: @escaping (BambuddyServer) -> BambuddyClient = { BambuddyClient(server: $0) }
    ) {
        self.server = server
        self.makeClient = makeClient
    }

    var client: BambuddyClient? {
        server.map(makeClient)
    }

    func printerName(_ id: Int?) -> String? {
        printers.first { $0.id == id }?.name
    }

    /// Saves the server after a successful request.
    func connect(to newServer: BambuddyServer) async throws {
        printers = try await makeClient(newServer).printers()
        BambuddyServer.saved = newServer
        server = newServer
        appLog(.info, category: "Bambuddy", "Connected, \(printers.count) printers")
    }

    func disconnect() {
        BambuddyServer.saved = nil
        server = nil
        printers = []
    }

    func loadPrinters() async {
        guard printers.isEmpty, let client else { return }
        printers = await (try? client.printers()) ?? []
    }
}
