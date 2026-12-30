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
        let cache = WidgetPrinterCache(printerID: printer.id)
        cache.state = snapshot

        // Notifications and Live Activity belong to the active printer
        if cache.isActivePrinter {
            let actions = NotificationEvaluator.evaluate(
                contentState: snapshot.contentState,
                amsUnits: snapshot.amsUnits
            )
            await LocalNotificationScheduler.shared.execute(actions)
            await LiveActivityManager.shared.update(contentState: snapshot.contentState)
            await LiveActivityManager.shared.endIfNeeded(contentState: snapshot.contentState)
        }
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
