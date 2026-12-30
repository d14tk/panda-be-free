import Foundation
import Networking
import PandaLogger
import PandaModels

private let logCategory = "Bambuddy"

/// Spool inventory of the connected Bambuddy server.
@MainActor
@Observable
final class FilamentViewModel {
    enum Sorting: String, CaseIterable, Identifiable {
        case newest, material, remaining

        var id: String {
            rawValue
        }
    }

    private(set) var server: BambuddyServer?
    private(set) var spools: [BambuddySpool] = []
    private(set) var locations: [BambuddyLocation] = []
    private(set) var assignments: [BambuddyAssignment] = []
    private(set) var isLoading = false
    private(set) var hasLoaded = false
    var errorMessage: String?

    var search = ""
    var material: String?
    var sorting = Sorting.newest
    var showArchived = false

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

    var materials: [String] {
        Set(spools.map(\.material)).sorted()
    }

    var visibleSpools: [BambuddySpool] {
        let filtered = spools.filter {
            $0.isArchived == showArchived
                && (material == nil || $0.material == material)
                && (search.isEmpty || $0.matches(search))
        }
        return switch sorting {
        case .newest: filtered.sorted { $0.id > $1.id }
        case .material: filtered.sorted { ($0.materialName, $0.id) < ($1.materialName, $1.id) }
        case .remaining: filtered.sorted { ($0.remainingWeight, $0.id) < ($1.remainingWeight, $1.id) }
        }
    }

    func spool(id: Int) -> BambuddySpool? {
        spools.first { $0.id == id }
    }

    func assignment(of spoolID: Int) -> BambuddyAssignment? {
        assignments.first { $0.spoolId == spoolID }
    }

    // MARK: - Server

    /// Saves the server after a successful request.
    func connect(to newServer: BambuddyServer) async throws {
        let client = makeClient(newServer)
        spools = try await client.spools(includeArchived: true)
        BambuddyServer.saved = newServer
        server = newServer
        appLog(.info, category: logCategory, "Connected, \(spools.count) spools")
        await load()
    }

    func disconnect() {
        BambuddyServer.saved = nil
        server = nil
        spools = []
        locations = []
        assignments = []
        hasLoaded = false
        errorMessage = nil
    }

    // MARK: - Loading

    func load() async {
        guard let client, !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            async let spools = client.spools(includeArchived: true)
            async let assignments = client.assignments()
            async let locations = client.locations()
            self.spools = try await spools
            self.assignments = try await assignments
            self.locations = try await locations
            errorMessage = nil
            hasLoaded = true
        } catch is CancellationError {
            // The view disappeared
        } catch {
            appLog(.error, category: logCategory, "Loading failed: \(error.localizedDescription)")
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Changes

    /// Creates a spool, or updates `original` with the changed fields.
    func save(_ draft: BambuddySpoolDraft, original: BambuddySpool?) async throws {
        guard let client else { return }
        let saved = if let original {
            try await client.updateSpool(id: original.id, from: BambuddySpoolDraft(original), to: draft)
        } else {
            try await client.createSpool(draft)
        }
        if let index = spools.firstIndex(where: { $0.id == saved.id }) {
            spools[index] = saved
        } else {
            spools.append(saved)
        }
    }

    func setArchived(_ archived: Bool, spool: BambuddySpool) async throws {
        guard let client else { return }
        if archived {
            try await client.archiveSpool(id: spool.id)
        } else {
            try await client.restoreSpool(id: spool.id)
        }
        await load()
    }

    func delete(_ spool: BambuddySpool) async throws {
        guard let client else { return }
        try await client.deleteSpool(id: spool.id)
        spools.removeAll { $0.id == spool.id }
        assignments.removeAll { $0.spoolId == spool.id }
    }

    func assign(_ spool: BambuddySpool, to slot: BambuddySlot, of printer: BambuddyPrinter) async throws -> BambuddyAssignment? {
        guard let client else { return nil }
        // Taking the spool out of its previous slot is what choosing a new one means
        let assignment = try await client.assign(spoolID: spool.id, printerID: printer.id, slot: slot, move: true)
        await load()
        return assignment
    }

    func unassign(_ assignment: BambuddyAssignment) async throws {
        guard let client else { return }
        try await client.unassign(assignment)
        assignments.removeAll { $0.id == assignment.id }
    }
}
