import Foundation
import PandaModels

/// Keeps the notifications and the Live Activity of a printer up to date with its state.
public struct PrinterAlerts: Sendable {
    public static let shared = PrinterAlerts()

    private let scheduler: any NotificationScheduling
    private let activities: any LiveActivityManaging

    public init(
        scheduler: any NotificationScheduling = LocalNotificationScheduler.shared,
        activities: any LiveActivityManaging = LiveActivityManager.shared
    ) {
        self.scheduler = scheduler
        self.activities = activities
    }

    /// - Parameter canStart: iOS only allows new Live Activities while the app is open.
    public func handle(_ snapshot: PrinterStateSnapshot, of printer: PrinterProfile?, canStart: Bool) async {
        if let printer, !printer.showsAlerts {
            await remove(printerID: printer.id)
            return
        }
        let state = snapshot.contentState
        await scheduler.execute(NotificationEvaluator.evaluate(
            contentState: state,
            amsUnits: snapshot.amsUnits,
            printer: printer
        ))
        if canStart {
            await activities.startIfNeeded(contentState: state, printerID: printer?.id, printerName: printer?.displayName ?? "")
        }
        await activities.update(contentState: state, printerID: printer?.id)
        await activities.endIfNeeded(contentState: state, printerID: printer?.id)
    }

    /// For printers that were removed or switched off.
    public func remove(printerID: UUID) async {
        await scheduler.cancelAll(withPrefix: printerID.uuidString)
        await activities.end(printerID: printerID)
    }
}
