import PandaModels
import SwiftUI
import WidgetKit

// MARK: - Timeline Entry

struct AMSWidgetEntry: TimelineEntry {
    let date: Date
    let state: AMSWidgetState
    var printerName: String?
    let refreshId = UUID()
}

enum AMSWidgetState: Sendable {
    case data(AMSUnitSnapshot, activeTrayIndex: Int?)
    case noAMS
    case loading
    case error(String)
    case notConfigured
}

// MARK: - Timeline Provider

struct AMSWidgetProvider: AppIntentTimelineProvider {
    func placeholder(in _: Context) -> AMSWidgetEntry {
        AMSWidgetEntry(date: .now, state: .loading)
    }

    func snapshot(for configuration: SelectPrinterIntent, in context: Context) async -> AMSWidgetEntry {
        if context.isPreview {
            return AMSWidgetEntry(date: .now, state: .data(AMSUnitSnapshot.mock, activeTrayIndex: 1))
        }
        guard let printer = configuration.profile else {
            return AMSWidgetEntry(date: .now, state: .notConfigured)
        }
        let cached = WidgetPrinterCache(printerID: printer.id).state
        return AMSWidgetEntry(
            date: .now,
            state: cached.map(amsState) ?? .loading,
            printerName: printer.displayName
        )
    }

    func timeline(for configuration: SelectPrinterIntent, in _: Context) async -> Timeline<AMSWidgetEntry> {
        guard let printer = configuration.profile else {
            let entry = AMSWidgetEntry(date: .now, state: .notConfigured)
            return Timeline(entries: [entry], policy: .after(.now.addingTimeInterval(60 * 60)))
        }

        let state: AMSWidgetState
        do {
            state = try await amsState(from: WidgetPrinterLoader.fetchState(of: printer))
        } catch {
            // Fall back to stale cache if available
            let cached = WidgetPrinterCache(printerID: printer.id).state
            state = cached.map(amsState) ?? .error(error.localizedDescription)
        }
        let entry = AMSWidgetEntry(date: .now, state: state, printerName: printer.displayName)
        return Timeline(entries: [entry], policy: .after(WidgetPrinterLoader.nextRefresh))
    }

    private func amsState(from snapshot: PrinterStateSnapshot) -> AMSWidgetState {
        guard let firstUnit = snapshot.amsUnits.first else { return .noAMS }
        return .data(firstUnit, activeTrayIndex: snapshot.activeTrayIndex)
    }
}

// MARK: - Widget Definition

struct AMSWidget: Widget {
    let kind = WidgetKind.ams

    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: kind, intent: SelectPrinterIntent.self, provider: AMSWidgetProvider()) { entry in
            AMSWidgetView(entry: entry)
        }
        .configurationDisplayName("AMS Filaments")
        .description("Filament slots in your Bambu Lab AMS unit.")
        .supportedFamilies([.systemMedium])
    }
}

// MARK: - Preview Mock

extension AMSUnitSnapshot {
    static let mock = AMSUnitSnapshot(
        id: 0,
        amsTypeName: "AMS",
        humidityLevel: 2,
        humidityRaw: 35,
        temperature: 26.5,
        dryTimeRemaining: 0,
        trays: [
            AMSTraySnapshot(id: 0, materialType: "PLA", colorHex: "FFFF00FF", remainPercent: 85, isBambuFilament: true),
            AMSTraySnapshot(id: 1, materialType: "ABS", colorHex: "FF0000FF", remainPercent: 42, isBambuFilament: true),
            AMSTraySnapshot(id: 2, materialType: "PETG", colorHex: "0000FFFF", remainPercent: nil, isBambuFilament: false),
            AMSTraySnapshot(id: 3, materialType: nil, colorHex: nil, remainPercent: nil, isBambuFilament: false),
        ]
    )
}
