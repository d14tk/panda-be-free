import Foundation

/// Archive, print queue and projects.
public extension BambuddyClient {
    // MARK: - Archive

    func archives(limit: Int, offset: Int) async throws -> [BambuddyArchive] {
        try await get("archives/", query: ["limit": String(limit), "offset": String(offset)])
    }

    func searchArchives(_ text: String, limit: Int, offset: Int) async throws -> [BambuddyArchive] {
        try await get("archives/search", query: ["q": text, "limit": String(limit), "offset": String(offset)])
    }

    func thumbnail(archiveID: Int) async throws -> Data {
        try await request("GET", "archives/\(archiveID)/thumbnail")
    }

    func toggleFavorite(archiveID: Int) async throws -> BambuddyArchive {
        try await decode(request("POST", "archives/\(archiveID)/favorite"))
    }

    func setProject(_ projectID: Int?, archiveID: Int) async throws -> BambuddyArchive {
        try await send("PATCH", "archives/\(archiveID)", body: ["project_id": projectID.map { .int($0) } ?? .null])
    }

    func deleteArchive(id: Int) async throws {
        try await request("DELETE", "archives/\(id)")
    }

    // MARK: - Queue

    func queue() async throws -> [BambuddyQueueItem] {
        try await get("queue/", query: ["status": "pending,printing"])
    }

    func queueHistory(limit: Int) async throws -> [BambuddyQueueItem] {
        struct Page: Decodable {
            let items: [BambuddyQueueItem]
        }
        let page: Page = try await get("queue/history", query: ["limit": String(limit)])
        return page.items
    }

    /// - Parameter startAutomatically: If false, the job waits until it is released with `startQueueItem`.
    func enqueue(archiveID: Int, printerID: Int, startAutomatically: Bool) async throws -> BambuddyQueueItem {
        try await send("POST", "queue/", body: [
            "archive_id": .int(archiveID),
            "printer_id": .int(printerID),
            "manual_start": .bool(!startAutomatically),
        ])
    }

    /// Releases a waiting job. Throws `conflict` if the filament is insufficient or missing,
    /// unless the check is skipped.
    func startQueueItem(id: Int, skipFilamentCheck: Bool) async throws {
        try await request("POST", "queue/\(id)/start", query: ["skip_filament_check": String(skipFilamentCheck)])
    }

    /// Removes a waiting job from the queue.
    func cancelQueueItem(id: Int) async throws {
        try await request("POST", "queue/\(id)/cancel")
    }

    /// Stops a running print.
    func stopQueueItem(id: Int) async throws {
        try await request("POST", "queue/\(id)/stop")
    }

    /// Keeps the used positions and distributes them in the given order.
    func reorderQueue(_ items: [BambuddyQueueItem]) async throws {
        struct Body: Encodable {
            struct Item: Encodable {
                let id: Int
                let position: Int
            }

            let items: [Item]
        }
        let positions = items.map(\.position).sorted()
        let body = Body(items: zip(items, positions).map { Body.Item(id: $0.id, position: $1) })
        try await request("POST", "queue/reorder", bodyData: JSONEncoder().encode(body))
    }

    // MARK: - Projects

    func projects() async throws -> [BambuddyProject] {
        try await get("projects/")
    }

    func project(id: Int) async throws -> BambuddyProjectDetail {
        try await get("projects/\(id)")
    }

    func createProject(name: String, description: String) async throws -> BambuddyProjectDetail {
        try await send("POST", "projects/", body: [
            "name": .string(name),
            "description": description.isEmpty ? .null : .string(description),
        ])
    }

    /// - Parameter status: active, completed or archived
    func setStatus(_ status: String, projectID: Int) async throws -> BambuddyProjectDetail {
        try await send("PATCH", "projects/\(projectID)", body: ["status": .string(status)])
    }

    func archives(projectID: Int) async throws -> [BambuddyArchive] {
        try await get("projects/\(projectID)/archives")
    }

    func parts(projectID: Int) async throws -> [BambuddyPart] {
        try await get("projects/\(projectID)/bom")
    }

    func setAcquired(_ quantity: Int, part: BambuddyPart, projectID: Int) async throws -> BambuddyPart {
        try await send("PATCH", "projects/\(projectID)/bom/\(part.id)", body: ["quantity_acquired": .int(quantity)])
    }
}
