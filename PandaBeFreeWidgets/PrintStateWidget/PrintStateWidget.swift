import PandaModels
import SwiftUI
import WidgetKit

// MARK: - Timeline Entry

struct PrintStateWidgetEntry: TimelineEntry {
    let date: Date
    let state: PrintStateWidgetState
    var printerName: String?
    let refreshId = UUID()
}

enum PrintStateWidgetState: Sendable {
    case data(PrinterAttributes.ContentState)
    case loading
    case error(String)
    case notConfigured
}

// MARK: - Timeline Provider

struct PrintStateWidgetProvider: AppIntentTimelineProvider {
    func placeholder(in _: Context) -> PrintStateWidgetEntry {
        PrintStateWidgetEntry(date: .now, state: .loading)
    }

    func snapshot(for configuration: SelectPrinterIntent, in context: Context) async -> PrintStateWidgetEntry {
        if context.isPreview {
            return PrintStateWidgetEntry(date: .now, state: .data(.mockPrinting))
        }
        guard let printer = configuration.profile else {
            return PrintStateWidgetEntry(date: .now, state: .notConfigured)
        }
        let cached = WidgetPrinterCache(printerID: printer.id).state
        return PrintStateWidgetEntry(
            date: .now,
            state: cached.map { .data($0.contentState) } ?? .loading,
            printerName: printer.displayName
        )
    }

    func timeline(for configuration: SelectPrinterIntent, in _: Context) async -> Timeline<PrintStateWidgetEntry> {
        guard let printer = configuration.profile else {
            let entry = PrintStateWidgetEntry(date: .now, state: .notConfigured)
            return Timeline(entries: [entry], policy: .after(.now.addingTimeInterval(60 * 60)))
        }

        let state: PrintStateWidgetState
        do {
            state = try await .data(WidgetPrinterLoader.fetchState(of: printer).contentState)
        } catch {
            // Fall back to stale cache if available
            let cached = WidgetPrinterCache(printerID: printer.id).state
            state = cached.map { .data($0.contentState) } ?? .error(error.localizedDescription)
        }
        let entry = PrintStateWidgetEntry(date: .now, state: state, printerName: printer.displayName)
        return Timeline(entries: [entry], policy: .after(WidgetPrinterLoader.nextRefresh))
    }
}

// MARK: - Widget Definition

struct PrintStateWidget: Widget {
    let kind = WidgetKind.printState

    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: kind, intent: SelectPrinterIntent.self, provider: PrintStateWidgetProvider()) { entry in
            PrintStateWidgetView(entry: entry)
        }
        .configurationDisplayName("Print Status")
        .description("Current print job status from your Bambu Lab 3D printer.")
        .supportedFamilies([.systemMedium])
    }
}
