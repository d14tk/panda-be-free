import PandaModels
import SwiftUI
import WidgetKit

// MARK: - Timeline Entry

struct CameraWidgetEntry: TimelineEntry {
    let date: Date
    let state: CameraWidgetState
    let isLightOn: Bool
    var printerID: UUID?
    var printerName: String?
}

enum CameraWidgetState: Sendable {
    case snapshot(Data, capturedAt: Date)
    case loading
    case error(String)
    case notConfigured
}

// MARK: - Timeline Provider

struct CameraWidgetProvider: AppIntentTimelineProvider {
    func placeholder(in _: Context) -> CameraWidgetEntry {
        CameraWidgetEntry(date: .now, state: .loading, isLightOn: false)
    }

    func snapshot(for configuration: SelectPrinterIntent, in context: Context) async -> CameraWidgetEntry {
        if context.isPreview {
            return CameraWidgetEntry(date: .now, state: .loading, isLightOn: false)
        }
        guard let printer = configuration.profile else {
            return CameraWidgetEntry(date: .now, state: .notConfigured, isLightOn: false)
        }
        return entry(for: printer, state: cachedImage(of: printer) ?? .loading)
    }

    func timeline(for configuration: SelectPrinterIntent, in _: Context) async -> Timeline<CameraWidgetEntry> {
        guard let printer = configuration.profile else {
            let entry = CameraWidgetEntry(date: .now, state: .notConfigured, isLightOn: false)
            return Timeline(entries: [entry], policy: .after(.now.addingTimeInterval(60 * 60)))
        }

        let state: CameraWidgetState
        do {
            state = try await .snapshot(WidgetPrinterLoader.captureImage(of: printer), capturedAt: .now)
        } catch {
            state = cachedImage(of: printer) ?? .error(error.localizedDescription)
        }
        return Timeline(entries: [entry(for: printer, state: state)], policy: .after(WidgetPrinterLoader.nextRefresh))
    }

    private func cachedImage(of printer: PrinterProfile) -> CameraWidgetState? {
        WidgetPrinterCache(printerID: printer.id).cameraImage.map { .snapshot($0.data, capturedAt: $0.date) }
    }

    private func entry(for printer: PrinterProfile, state: CameraWidgetState) -> CameraWidgetEntry {
        CameraWidgetEntry(
            date: .now,
            state: state,
            isLightOn: WidgetPrinterCache(printerID: printer.id).state?.chamberLightOn ?? false,
            printerID: printer.id,
            printerName: printer.displayName
        )
    }
}

// MARK: - Widget Definition

struct CameraWidget: Widget {
    let kind = WidgetKind.camera

    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: kind, intent: SelectPrinterIntent.self, provider: CameraWidgetProvider()) { entry in
            CameraWidgetView(entry: entry)
        }
        .configurationDisplayName("Printer Camera")
        .description("Live snapshot from your Bambu Lab 3D printer camera.")
        .supportedFamilies([.systemMedium])
    }
}
