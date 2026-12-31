import Foundation

/// JSON value of a request body. `null` clears a field on the server.
public enum BambuddyValue: Encodable, Equatable, Sendable {
    case string(String)
    case int(Int)
    case double(Double)
    case bool(Bool)
    case null

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case let .string(value): try container.encode(value)
        case let .int(value): try container.encode(value)
        case let .double(value): try container.encode(value)
        case let .bool(value): try container.encode(value)
        case .null: try container.encodeNil()
        }
    }
}

/// Editable fields of a spool.
public struct BambuddySpoolDraft: Equatable, Sendable {
    public var material = "PLA"
    public var subtype = ""
    public var brand = ""
    public var colorName = ""
    /// RRGGBBAA
    public var rgba: String?
    public var labelWeight = 1000
    public var coreWeight = 250
    public var remainingWeight: Double = 1000
    public var costPerKg: Double?
    public var locationId: Int?
    public var note = ""

    public init() {}

    public init(_ spool: BambuddySpool) {
        material = spool.material
        subtype = spool.subtype ?? ""
        brand = spool.brand ?? ""
        colorName = spool.colorName ?? ""
        rgba = spool.rgba
        labelWeight = spool.labelWeight ?? 1000
        coreWeight = spool.coreWeight ?? 250
        remainingWeight = spool.remainingWeight
        costPerKg = spool.costPerKg
        locationId = spool.locationId
        note = spool.note ?? ""
    }

    public var isValid: Bool {
        !material.trimmingCharacters(in: .whitespaces).isEmpty
            && labelWeight > 0
            && coreWeight >= 0
            && (0...Double(labelWeight)).contains(remainingWeight)
    }

    var allValues: [String: BambuddyValue] {
        func text(_ value: String) -> BambuddyValue {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? .null : .string(trimmed)
        }
        return [
            "material": text(material),
            "subtype": text(subtype),
            "brand": text(brand),
            "color_name": text(colorName),
            "rgba": rgba.map { .string($0) } ?? .null,
            "label_weight": .int(labelWeight),
            "core_weight": .int(coreWeight),
            "weight_used": .double(max(0, Double(labelWeight) - remainingWeight)),
            "cost_per_kg": costPerKg.map { .double($0) } ?? .null,
            "location_id": locationId.map { .int($0) } ?? .null,
            "note": text(note),
        ]
    }

    func changes(from original: BambuddySpoolDraft) -> [String: BambuddyValue] {
        let before = original.allValues
        return allValues.filter { before[$0.key] != $0.value }
    }
}
