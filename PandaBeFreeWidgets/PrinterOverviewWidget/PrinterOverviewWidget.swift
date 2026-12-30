import PandaModels
import SwiftUI
import WidgetKit

// MARK: - Timeline Entry

struct PrinterOverviewEntry: TimelineEntry {
    let date: Date
    let cameraState: CameraHalfState
    let printState: PrintHalfState
    let isLightOn: Bool
    let isConfigured: Bool
    var printerID: UUID?
    var printerName: String?
}

enum CameraHalfState: Sendable {
    case snapshot(Data, capturedAt: Date)
    case loading
    case error(String)
}

enum PrintHalfState: Sendable {
    case data(PrinterAttributes.ContentState)
    case loading
    case error(String)
}

// MARK: - Timeline Provider

struct PrinterOverviewProvider: AppIntentTimelineProvider {
    func placeholder(in _: Context) -> PrinterOverviewEntry {
        PrinterOverviewEntry(date: .now, cameraState: .loading, printState: .loading, isLightOn: false, isConfigured: true)
    }

    func snapshot(for configuration: SelectPrinterIntent, in context: Context) async -> PrinterOverviewEntry {
        if context.isPreview {
            return PrinterOverviewEntry(date: .now, cameraState: .loading, printState: .data(.mockPrinting), isLightOn: false, isConfigured: true)
        }
        guard let printer = configuration.profile else { return notConfigured }
        return entry(
            for: printer,
            cameraState: cachedImage(of: printer) ?? .loading,
            printState: cachedState(of: printer) ?? .loading
        )
    }

    func timeline(for configuration: SelectPrinterIntent, in _: Context) async -> Timeline<PrinterOverviewEntry> {
        guard let printer = configuration.profile else {
            return Timeline(entries: [notConfigured], policy: .after(.now.addingTimeInterval(60 * 60)))
        }

        async let camera = loadCamera(of: printer)
        async let print = loadState(of: printer)
        let (cameraState, printState) = await (camera, print)

        return Timeline(
            entries: [entry(for: printer, cameraState: cameraState, printState: printState)],
            policy: .after(WidgetPrinterLoader.nextRefresh)
        )
    }

    private var notConfigured: PrinterOverviewEntry {
        PrinterOverviewEntry(date: .now, cameraState: .loading, printState: .loading, isLightOn: false, isConfigured: false)
    }

    private func loadCamera(of printer: PrinterProfile) async -> CameraHalfState {
        do {
            return try await .snapshot(WidgetPrinterLoader.captureImage(of: printer), capturedAt: .now)
        } catch {
            return cachedImage(of: printer) ?? .error(error.localizedDescription)
        }
    }

    private func loadState(of printer: PrinterProfile) async -> PrintHalfState {
        do {
            return try await .data(WidgetPrinterLoader.fetchState(of: printer).contentState)
        } catch {
            return cachedState(of: printer) ?? .error(error.localizedDescription)
        }
    }

    private func cachedImage(of printer: PrinterProfile) -> CameraHalfState? {
        WidgetPrinterCache(printerID: printer.id).cameraImage.map { .snapshot($0.data, capturedAt: $0.date) }
    }

    private func cachedState(of printer: PrinterProfile) -> PrintHalfState? {
        WidgetPrinterCache(printerID: printer.id).state.map { .data($0.contentState) }
    }

    private func entry(
        for printer: PrinterProfile,
        cameraState: CameraHalfState,
        printState: PrintHalfState
    ) -> PrinterOverviewEntry {
        PrinterOverviewEntry(
            date: .now,
            cameraState: cameraState,
            printState: printState,
            isLightOn: WidgetPrinterCache(printerID: printer.id).state?.chamberLightOn ?? false,
            isConfigured: true,
            printerID: printer.id,
            printerName: printer.displayName
        )
    }
}

// MARK: - Widget Definition

struct PrinterOverviewWidget: Widget {
    let kind = WidgetKind.printerOverview

    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: kind, intent: SelectPrinterIntent.self, provider: PrinterOverviewProvider()) { entry in
            PrinterOverviewWidgetView(entry: entry)
        }
        .configurationDisplayName("Printer Overview")
        .description("Camera snapshot and print status from your Bambu Lab 3D printer.")
        .supportedFamilies([.systemLarge])
    }
}
