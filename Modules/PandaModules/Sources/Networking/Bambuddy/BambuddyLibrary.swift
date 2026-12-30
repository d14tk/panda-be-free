import Foundation

/// A folder of the model library.
public struct BambuddyFolder: Decodable, Identifiable, Hashable, Sendable {
    public let id: Int
    public var name: String
    public var fileCount: Int?
    public var children: [BambuddyFolder]?
}

/// A model or sliced file in the library.
public struct BambuddyFile: Decodable, Identifiable, Hashable, Sendable {
    public let id: Int
    public var filename: String
    public var fileSize: Int
    public var thumbnailPath: String?
    public var printCount: Int
    public var createdAt: String
    public var printName: String?
    public var printTimeSeconds: Int?
    public var filamentUsedGrams: Double?
    public var slicedForModel: String?
    public var folderName: String?

    public var title: String {
        printName.flatMap { $0.isEmpty ? nil : $0 } ?? filename
    }

    public var date: Date? {
        BambuddyDate.parse(createdAt)
    }

    /// Only sliced files can be printed. A 3MF with a print time has been sliced as well.
    public var isPrintable: Bool {
        let name = filename.lowercased()
        return name.hasSuffix(".gcode") || name.contains(".gcode.") || (name.hasSuffix(".3mf") && printTimeSeconds != nil)
    }
}

public struct BambuddyPlate: Decodable, Identifiable, Hashable, Sendable {
    public let index: Int
    public var name: String?

    public var id: Int {
        index
    }
}

/// What a new queue item prints.
public enum BambuddyPrintSource: Hashable, Sendable {
    case archive(Int)
    case file(Int)
}

public extension BambuddyClient {
    func folders() async throws -> [BambuddyFolder] {
        try await get("library/folders")
    }

    /// - Parameter folderID: nil for the files outside of all folders
    func files(folderID: Int?) async throws -> [BambuddyFile] {
        try await get("library/files", query: folderID.map { ["folder_id": String($0)] } ?? ["include_root": "true"])
    }

    /// The files of all folders.
    func allFiles() async throws -> [BambuddyFile] {
        try await get("library/files", query: ["include_root": "false"])
    }

    func thumbnail(fileID: Int) async throws -> Data {
        try await request("GET", "library/files/\(fileID)/thumbnail")
    }

    func plates(fileID: Int) async throws -> [BambuddyPlate] {
        struct Response: Decodable {
            let plates: [BambuddyPlate]
        }
        let response: Response = try await get("library/files/\(fileID)/plates")
        return response.plates
    }

    /// - Parameter startAutomatically: If false, the job waits until it is released with `startQueueItem`.
    func enqueue(
        _ source: BambuddyPrintSource, plate: Int? = nil, printerID: Int, startAutomatically: Bool
    ) async throws -> BambuddyQueueItem {
        var body: [String: BambuddyValue] = [
            "printer_id": .int(printerID),
            "manual_start": .bool(!startAutomatically),
        ]
        switch source {
        case let .archive(id): body["archive_id"] = .int(id)
        case let .file(id): body["library_file_id"] = .int(id)
        }
        if let plate { body["plate_id"] = .int(plate) }
        return try await send("POST", "queue/", body: body)
    }
}
