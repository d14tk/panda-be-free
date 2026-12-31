import Foundation

// MARK: - Virtual Printers

/// A printer the server offers to slicers.
public struct BambuddyVirtualPrinter: Decodable, Identifiable, Hashable, Sendable {
    public struct Status: Decodable, Hashable, Sendable {
        public var running: Bool
        public var pendingFiles: Int?
    }

    public let id: Int
    public var name: String
    public var enabled: Bool
    /// library, review, queue or proxy
    public var mode: String
    public var modelName: String?
    public var serial: String?
    public var targetPrinterId: Int?
    public var bindIp: String?
    public var remoteInterfaceIp: String?
    public var autoDispatch: Bool?
    public var accessCodeSet: Bool?
    public var status: Status

    /// The address slicers connect to.
    public var address: String? {
        [remoteInterfaceIp, bindIp].compactMap(\.self).first { !$0.isEmpty }
    }
}

public struct BambuddyDiagnostic: Decodable, Sendable {
    public struct Check: Decodable, Identifiable, Sendable {
        public let id: String
        /// pass, warn, fail or skip
        public var status: String
    }

    /// ok, warnings or problems
    public var overall: String
    public var checks: [Check]
}

// MARK: - Maintenance

public struct BambuddyPrinterMaintenance: Decodable, Identifiable, Hashable, Sendable {
    public var printerId: Int
    public var printerName: String
    public var totalPrintHours: Double
    public var maintenanceItems: [BambuddyMaintenanceItem]
    public var dueCount: Int
    public var warningCount: Int

    public var id: Int {
        printerId
    }

    /// Due tasks first, disabled ones last.
    public var sortedItems: [BambuddyMaintenanceItem] {
        maintenanceItems.sorted { ($0.urgency, $0.name) < ($1.urgency, $1.name) }
    }
}

public struct BambuddyMaintenanceItem: Decodable, Identifiable, Hashable, Sendable {
    public enum Unit: String, Sendable {
        case hours, days, prints, grams
    }

    private enum CodingKeys: String, CodingKey {
        case id, printerId, enabled, intervalType, isDue, isWarning, lastPerformedAt
        case name = "maintenanceTypeName"
        case wikiUrl = "maintenanceTypeWikiUrl"
        case interval = "intervalHours"
        case hoursUntilDue, daysUntilDue, countUntilDue
    }

    public let id: Int
    public var printerId: Int
    public var name: String
    public var wikiUrl: String?
    public var enabled: Bool
    /// In the unit of the task, not only hours
    public var interval: Double
    public var intervalType: String
    public var hoursUntilDue: Double
    public var daysUntilDue: Double?
    public var countUntilDue: Double?
    public var isDue: Bool
    public var isWarning: Bool
    public var lastPerformedAt: String?

    public var unit: Unit {
        Unit(rawValue: intervalType) ?? .hours
    }

    /// Negative if overdue
    public var remaining: Double {
        switch unit {
        case .hours: hoursUntilDue
        case .days: daysUntilDue ?? 0
        case .prints, .grams: countUntilDue ?? 0
        }
    }

    /// 0 after maintenance, 1 when due
    public var progress: Double {
        interval > 0 ? min(max(1 - remaining / interval, 0), 1) : 0
    }

    public var lastPerformed: Date? {
        lastPerformedAt.flatMap(BambuddyDate.parse)
    }

    var urgency: Int {
        if !enabled { return 3 }
        if isDue { return 0 }
        return isWarning ? 1 : 2
    }
}

public struct BambuddyMaintenanceRecord: Decodable, Identifiable, Hashable, Sendable {
    public let id: Int
    public var performedAt: String
    public var hoursAtMaintenance: Double
    public var notes: String?

    public var date: Date? {
        BambuddyDate.parse(performedAt)
    }
}

// MARK: - Statistics

public struct BambuddyStatistics: Decodable, Sendable {
    public struct Entry: Identifiable, Hashable, Sendable {
        public let name: String
        public let count: Int

        public var id: String {
            name
        }
    }

    public var totalPrints: Int
    public var successfulPrints: Int
    public var failedPrints: Int
    public var cancelledPrints: Int?
    public var totalPrintTimeHours: Double
    public var totalFilamentGrams: Double
    public var totalCost: Double
    public var totalEnergyKwh: Double?
    public var totalEnergyCost: Double?
    public var printsByFilamentType: [String: Int]
    public var printsByPrinter: [String: Int]
    public var printerNames: [String: String]?

    /// Cancelled prints don't count, as on the server.
    public var successRate: Double? {
        let judged = successfulPrints + failedPrints
        return judged > 0 ? Double(successfulPrints) / Double(judged) : nil
    }

    public var filamentTypes: [Entry] {
        Self.sorted(printsByFilamentType.map { Entry(name: $0.key, count: $0.value) })
    }

    public var printers: [Entry] {
        Self.sorted(printsByPrinter.map { Entry(name: printerNames?[$0.key] ?? "#\($0.key)", count: $0.value) })
    }

    private static func sorted(_ entries: [Entry]) -> [Entry] {
        entries.sorted { ($1.count, $0.name) < ($0.count, $1.name) }
    }
}

// MARK: - Requests

public extension BambuddyClient {
    func virtualPrinters() async throws -> [BambuddyVirtualPrinter] {
        struct Response: Decodable {
            let printers: [BambuddyVirtualPrinter]
        }
        let response: Response = try await get("virtual-printers")
        return response.printers
    }

    func diagnose(virtualPrinterID: Int) async throws -> BambuddyDiagnostic {
        try await get("virtual-printers/\(virtualPrinterID)/diagnostic")
    }

    func maintenance() async throws -> [BambuddyPrinterMaintenance] {
        try await get("maintenance/overview")
    }

    func maintenanceHistory(itemID: Int) async throws -> [BambuddyMaintenanceRecord] {
        try await get("maintenance/items/\(itemID)/history")
    }

    /// Logs the maintenance and resets the counter.
    func performMaintenance(itemID: Int, notes: String) async throws {
        try await request("POST", "maintenance/items/\(itemID)/perform", bodyData: JSONEncoder().encode([
            "notes": notes.isEmpty ? BambuddyValue.null : .string(notes),
        ]))
    }

    func setMaintenanceEnabled(_ enabled: Bool, itemID: Int) async throws {
        try await request("PATCH", "maintenance/items/\(itemID)", bodyData: JSONEncoder().encode([
            "enabled": BambuddyValue.bool(enabled),
        ]))
    }

    /// - Parameter start: First day, nil for all prints
    func statistics(from start: Date?, timeZone: TimeZone = .current) async throws -> BambuddyStatistics {
        var query = ["tz": timeZone.identifier]
        if let start {
            query["date_from"] = start.formatted(Date.ISO8601FormatStyle(timeZone: timeZone).year().month().day())
        }
        return try await get("archives/stats", query: query)
    }
}
