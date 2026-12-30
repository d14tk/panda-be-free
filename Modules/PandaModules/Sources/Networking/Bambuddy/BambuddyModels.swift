import Foundation

/// A filament spool in the inventory of a Bambuddy server.
public struct BambuddySpool: Decodable, Identifiable, Hashable, Sendable {
    public let id: Int
    public var material: String
    public var subtype: String?
    public var colorName: String?
    /// RRGGBBAA
    public var rgba: String?
    public var brand: String?
    /// Filament weight of a full spool in grams.
    public var labelWeight: Int?
    /// Weight of the empty spool in grams.
    public var coreWeight: Int?
    public var weightUsed: Double?
    public var note: String?
    public var costPerKg: Double?
    public var category: String?
    public var lowStockThresholdPct: Int?
    public var storageLocation: String?
    public var locationId: Int?
    public var nozzleTempMin: Int?
    public var nozzleTempMax: Int?
    public var tagUid: String?
    public var trayUuid: String?
    public var lastUsed: String?
    public var archivedAt: String?

    public var isArchived: Bool {
        archivedAt != nil
    }

    public var hasTag: Bool {
        !(tagUid ?? "").isEmpty || !(trayUuid ?? "").isEmpty
    }

    /// Remaining filament in grams.
    public var remainingWeight: Double {
        max(0, Double(labelWeight ?? 0) - (weightUsed ?? 0))
    }

    public var remainingPercent: Int {
        guard let labelWeight, labelWeight > 0 else { return 0 }
        return min(100, Int((remainingWeight / Double(labelWeight) * 100).rounded()))
    }

    /// Below the threshold of the spool, 20 percent if it has none.
    public var isLow: Bool {
        remainingPercent <= (lowStockThresholdPct ?? 20)
    }

    /// Material with subtype, e.g. "PLA Matte".
    public var materialName: String {
        [material, subtype].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: " ")
    }

    public func matches(_ search: String) -> Bool {
        let words = search.split(separator: " ")
        let text = [String(id), material, subtype, colorName, brand, storageLocation, note, category]
            .compactMap(\.self)
            .joined(separator: " ")
        return words.allSatisfy { text.localizedCaseInsensitiveContains($0) }
    }
}

public struct BambuddyLocation: Decodable, Identifiable, Hashable, Sendable {
    public let id: Int
    public var name: String
    public var spoolCount: Int?
}

/// Spool assigned to an AMS slot of a printer.
public struct BambuddyAssignment: Decodable, Identifiable, Hashable, Sendable {
    public let id: Int
    public var spoolId: Int
    public var printerId: Int
    public var printerName: String?
    public var amsId: Int
    public var trayId: Int
    public var pendingConfig: Bool?
    public var printerOffline: Bool?

    public var slotLabel: String {
        BambuddySlot.label(amsId: amsId, trayId: trayId)
    }
}

/// Consumption of a spool by one print.
public struct BambuddySpoolUsage: Decodable, Identifiable, Hashable, Sendable {
    public let id: Int
    public var printName: String?
    public var weightUsed: Double
    public var status: String?
    public var createdAt: String

    public var date: Date? {
        BambuddyDate.parse(createdAt)
    }
}

public struct BambuddyPrinter: Decodable, Identifiable, Hashable, Sendable {
    public let id: Int
    public var name: String
    public var model: String?
}

public struct BambuddyPrinterStatus: Decodable, Sendable {
    public struct Unit: Decodable, Sendable {
        public let id: Int
        public var tray: [Tray]?
    }

    public struct Tray: Decodable, Sendable {
        public let id: Int
        public var trayColor: String?
        public var trayType: String?
        public var traySubBrands: String?
    }

    public var connected: Bool?
    public var ams: [Unit]?
    public var vtTray: [Tray]?

    /// All slots a spool can be assigned to: AMS units first, external spools last.
    public var slots: [BambuddySlot] {
        let ams = (ams ?? []).flatMap { unit in
            (unit.tray ?? []).map { BambuddySlot(amsId: unit.id, trayId: $0.id, tray: $0) }
        }
        let external = (vtTray ?? []).map {
            // Spool holders are 254 and 255 (slots 0 and 1), the rack uses 247-253 (slots 2-8)
            BambuddySlot(amsId: BambuddySlot.externalUnit, trayId: $0.id >= 254 ? $0.id - 254 : $0.id - 245, tray: $0)
        }
        return ams + external
    }
}

public struct BambuddySlot: Identifiable, Hashable, Sendable {
    static let externalUnit = 255

    public let amsId: Int
    public let trayId: Int
    public let material: String?
    /// RRGGBBAA
    public let color: String?

    init(amsId: Int, trayId: Int, tray: BambuddyPrinterStatus.Tray) {
        self.amsId = amsId
        self.trayId = trayId
        let name = [tray.traySubBrands, tray.trayType].compactMap(\.self).first { !$0.isEmpty }
        material = name
        color = name == nil ? nil : tray.trayColor
    }

    public var id: String {
        "\(amsId)-\(trayId)"
    }

    public var label: String {
        Self.label(amsId: amsId, trayId: trayId)
    }

    /// "A2" for an AMS, "3H-1" for an AMS 3H, "HT-A" for an AMS HT, "Ext" for the external spool holder.
    public static func label(amsId: Int, trayId: Int) -> String {
        func letter(_ index: Int) -> String {
            UnicodeScalar(UInt8(65 + min(max(index, 0), 25))).description
        }
        switch amsId {
        case externalUnit: return trayId == 0 ? "Ext" : "Ext \(trayId + 1)"
        case 32: return "3H-\(trayId + 1)"
        case 33: return "3P-\(trayId + 1)"
        case 128...: return "HT-\(letter(amsId - 128))"
        default: return "\(letter(amsId))\(trayId + 1)"
        }
    }
}

enum BambuddyDate {
    /// The server sends UTC, partly without a time zone and partly with fractional seconds.
    static func parse(_ text: String) -> Date? {
        let hasZone = text.hasSuffix("Z") || text.dropFirst(10).contains { $0 == "+" || $0 == "-" }
        let value = hasZone ? text : text + "Z"
        return (try? Date(value, strategy: .iso8601))
            ?? (try? Date(value, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
    }
}
