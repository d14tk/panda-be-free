import Foundation
import Networking
import PandaModels
import PandaNotifications

/// Watches the printers the dashboard isn't connected to, for their notifications and Live Activities.
enum PrinterMonitor {
    /// Saves a fetched state for the widgets and updates notifications and Live Activity.
    static func handle(_ snapshot: PrinterStateSnapshot, of printer: PrinterProfile, canStart: Bool) async {
        WidgetPrinterCache(printerID: printer.id).state = snapshot
        // The printer may have been changed or removed since the request
        guard let current = SharedSettings.printers.first(where: { $0.id == printer.id }) else { return }
        await PrinterAlerts.shared.handle(snapshot, of: current, canStart: canStart)
    }

    /// Fetches the other printers once, one after the other.
    /// - Parameter canStart: Whether the app is open, so that Live Activities may start
    static func refreshOthers(canStart: Bool) async {
        let selectedID = SharedSettings.selectedPrinter?.id
        for printer in SharedSettings.printers where printer.id != selectedID && printer.showsAlerts {
            guard !Task.isCancelled else { return }
            // An unreachable printer keeps its last state, the Live Activity marks it as outdated
            guard let snapshot = try? await WidgetMQTTService.fetchSnapshot(
                ip: printer.ip,
                accessCode: printer.accessCode,
                serial: printer.serial
            ) else { continue }
            await handle(snapshot, of: printer, canStart: canStart)
        }
    }

    /// Runs until the surrounding task is cancelled.
    static func poll() async {
        while !Task.isCancelled {
            await refreshOthers(canStart: true)
            try? await Task.sleep(for: .seconds(30))
        }
    }
}
