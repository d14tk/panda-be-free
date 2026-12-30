import Foundation

/// A finished or running print in the archive.
public struct BambuddyArchive: Decodable, Identifiable, Hashable, Sendable {
    public let id: Int
    public var printerId: Int?
    public var projectId: Int?
    public var projectName: String?
    public var filename: String
    public var printName: String?
    public var status: String
    public var thumbnailPath: String?
    public var printTimeSeconds: Int?
    public var actualTimeSeconds: Int?
    public var filamentUsedGrams: Double?
    public var filamentType: String?
    public var filamentColor: String?
    public var layerHeight: Double?
    public var nozzleDiameter: Double?
    public var slicedForModel: String?
    public var completedAt: String?
    public var createdAt: String?
    public var lastRunAt: String?
    public var isFavorite: Bool?
    public var notes: String?
    public var tags: String?
    public var cost: Double?
    public var failureReason: String?
    public var runCount: Int?

    public var title: String {
        printName.flatMap { $0.isEmpty ? nil : $0 } ?? filename
    }

    public var date: Date? {
        (lastRunAt ?? completedAt ?? createdAt).flatMap(BambuddyDate.parse)
    }

    public var duration: Int? {
        actualTimeSeconds ?? printTimeSeconds
    }

    public var outcome: BambuddyPrintOutcome {
        BambuddyPrintOutcome(status: status)
    }
}

/// Status of archives and queue items, reduced to what the app distinguishes.
public enum BambuddyPrintOutcome: Sendable {
    case waiting, printing, completed, failed, cancelled, unknown

    public init(status: String) {
        self = switch status.lowercased() {
        case "pending": .waiting
        case "printing", "running": .printing
        case "completed", "success": .completed
        case "failed": .failed
        case "cancelled", "canceled", "aborted", "stopped", "skipped": .cancelled
        default: .unknown
        }
    }
}

/// A job in the print queue.
public struct BambuddyQueueItem: Decodable, Identifiable, Hashable, Sendable {
    public let id: Int
    public var printerId: Int?
    public var printerName: String?
    public var targetModel: String?
    public var archiveId: Int?
    public var position: Int
    public var scheduledTime: String?
    public var manualStart: Bool?
    public var waitingReason: String?
    public var status: String
    public var errorMessage: String?
    public var archiveName: String?
    public var libraryFileName: String?
    public var printTimeSeconds: Int?
    public var filamentUsedGrams: Double?
    public var filamentType: String?

    public var title: String {
        archiveName ?? libraryFileName ?? "#\(id)"
    }

    public var printer: String? {
        printerName ?? targetModel
    }

    public var outcome: BambuddyPrintOutcome {
        BambuddyPrintOutcome(status: status)
    }

    public var scheduledDate: Date? {
        scheduledTime.flatMap(BambuddyDate.parse)
    }

    /// Only starts after someone releases it.
    public var needsRelease: Bool {
        outcome == .waiting && manualStart == true
    }
}

public struct BambuddyProject: Decodable, Identifiable, Hashable, Sendable {
    public let id: Int
    public var name: String
    public var description: String?
    /// #RRGGBB
    public var color: String?
    public var status: String
    public var targetCount: Int?
    public var dueDate: String?
    public var priority: String?
    public var archiveCount: Int?
    public var completedCount: Int?
    public var failedCount: Int?
    public var queueCount: Int?
    public var progressPercent: Double?

    public var isActive: Bool {
        status == "active"
    }
}

public struct BambuddyProjectDetail: Decodable, Identifiable, Sendable {
    public struct Stats: Decodable, Sendable {
        public var completedPrints: Int?
        public var failedPrints: Int?
        public var queuedPrints: Int?
        public var totalPrintTimeHours: Double?
        public var totalFilamentGrams: Double?
        public var progressPercent: Double?
        public var estimatedCost: Double?
    }

    public let id: Int
    public var name: String
    public var description: String?
    public var status: String
    public var notes: String?
    public var dueDate: String?
    public var targetCount: Int?
    public var stats: Stats?
}

/// Purchased part of a project.
public struct BambuddyPart: Decodable, Identifiable, Hashable, Sendable {
    public let id: Int
    public var name: String
    public var quantityNeeded: Int
    public var quantityAcquired: Int
    public var remarks: String?

    public var isComplete: Bool {
        quantityAcquired >= quantityNeeded
    }
}
