import Foundation
import Networking
import PandaModels
import PandaNotifications

/// Fetches fresh data of one printer for the widgets and keeps it as a fallback.
enum WidgetPrinterLoader {
    static var nextRefresh: Date {
        .now.addingTimeInterval(15 * 60)
    }

    static func fetchState(of printer: PrinterProfile) async throws -> PrinterStateSnapshot {
        let snapshot = try await WidgetMQTTService.fetchSnapshot(
            ip: printer.ip,
            accessCode: printer.accessCode,
            serial: printer.serial
        )
        WidgetPrinterCache(printerID: printer.id).state = snapshot
        await PrinterAlerts.shared.handle(snapshot, of: printer, canStart: false)
        return snapshot
    }

    static func captureImage(of printer: PrinterProfile) async throws -> Data {
        let data = try await CameraSnapshotService.captureSnapshot(
            ip: printer.ip,
            accessCode: printer.accessCode,
            printerType: printer.model?.cameraProtocol ?? SharedSettings.printerType
        )
        WidgetPrinterCache(printerID: printer.id).storeCameraImage(data)
        return data
    }
}
