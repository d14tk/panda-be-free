import BackgroundTasks
import Networking
import PandaLogger
import PandaModels
import PandaNotifications
import UIKit
import WidgetKit

private let logCategory = "Background"

class AppDelegate: NSObject, UIApplicationDelegate {
    static var orientationLock: UIInterfaceOrientationMask = .portrait

    static let bgTaskIdentifier = "com.pandabefree.liveactivity.refresh"

    func application(
        _: UIApplication,
        didFinishLaunchingWithOptions _: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        BGTaskScheduler.shared.register(
            forTaskWithIdentifier: Self.bgTaskIdentifier,
            // The handler is main actor isolated, so it has to be called on the main queue
            using: .main
        ) { task in
            guard let refreshTask = task as? BGAppRefreshTask else { return }
            Self.handleBackgroundRefresh(refreshTask)
        }
        return true
    }

    func application(
        _: UIApplication,
        supportedInterfaceOrientationsFor _: UIWindow?
    ) -> UIInterfaceOrientationMask {
        Self.orientationLock
    }

    /// Schedule the next background refresh. iOS decides when it actually runs.
    static func scheduleBackgroundRefresh() {
        let request = BGAppRefreshTaskRequest(identifier: bgTaskIdentifier)
        request.earliestBeginDate = Date.now.addingTimeInterval(15 * 60)
        do {
            try BGTaskScheduler.shared.submit(request)
            appLog(.info, category: logCategory, "Background refresh scheduled")
        } catch {
            appLog(.error, category: logCategory, "Background refresh could not be scheduled: \(error)")
        }
    }

    private static func handleBackgroundRefresh(_ task: BGAppRefreshTask) {
        // Schedule the next run first, so a failed or expired run doesn't end the chain
        scheduleBackgroundRefresh()

        let fetchTask = Task {
            let success = await refreshActivePrinter()
            task.setTaskCompleted(success: success)
        }

        task.expirationHandler = {
            fetchTask.cancel()
        }
    }

    /// Fetch the active printer once and update cache, notifications, Live Activity and widgets.
    private static func refreshActivePrinter() async -> Bool {
        guard SharedSettings.hasConfiguration else { return true }
        do {
            let snapshot = try await WidgetMQTTService.fetchSnapshot(
                ip: SharedSettings.printerIP,
                accessCode: SharedSettings.printerAccessCode,
                serial: SharedSettings.printerSerial
            )
            SharedSettings.cachedPrinterState = snapshot
            let actions = NotificationEvaluator.evaluate(
                contentState: snapshot.contentState,
                amsUnits: snapshot.amsUnits
            )
            await LocalNotificationScheduler.shared.execute(actions)
            await LiveActivityManager.shared.update(contentState: snapshot.contentState)
            await LiveActivityManager.shared.endIfNeeded(contentState: snapshot.contentState)
            WidgetCenter.shared.reloadAllTimelines()
            appLog(.info, category: logCategory, "Background refresh finished")
            return true
        } catch {
            // Leave the Live Activity as-is, its staleDate handles the UI
            appLog(.warning, category: logCategory, "Background refresh failed: \(error.localizedDescription)")
            return false
        }
    }
}
