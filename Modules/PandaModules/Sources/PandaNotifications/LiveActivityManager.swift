import ActivityKit
import Foundation
import PandaModels
import Synchronization

/// Protocol for Live Activity management, enabling dependency injection and testing.
/// The printer ID is nil only for configurations without a saved printer.
public protocol LiveActivityManaging: Sendable {
    func startIfNeeded(contentState: PrinterAttributes.ContentState, printerID: UUID?, printerName: String) async
    func update(contentState: PrinterAttributes.ContentState, printerID: UUID?) async
    func endIfNeeded(contentState: PrinterAttributes.ContentState, printerID: UUID?) async
    /// End the activity of a printer immediately, whatever its state is.
    func end(printerID: UUID) async
    /// End the activities of all printers that are no longer saved.
    func endAll(except printerIDs: [UUID]) async
    var isActivityActive: Bool { get }
}

/// Manages the Live Activities using local-only updates (no APNs). Each printer has its own one.
///
/// Thread-safe and idempotent — safe to call from multiple widgets concurrently.
public final class LiveActivityManager: LiveActivityManaging, @unchecked Sendable {
    public static let shared = LiveActivityManager()

    private typealias PrinterActivity = Activity<PrinterAttributes>

    private let staleDuration: TimeInterval = 120 // 2 minutes
    private let completedDismissalDuration: TimeInterval = 14400 // 4 hours

    /// Two updates of the same printer must not both start an activity.
    private let requestLock = Mutex(())

    public init() {}

    public var isActivityActive: Bool {
        PrinterActivity.activities.contains(where: Self.isRunning)
    }

    /// Finished activities stay visible for a while, but can't be updated anymore.
    private static func isRunning(_ activity: PrinterActivity) -> Bool {
        activity.activityState == .active || activity.activityState == .stale
    }

    private static func running(_ printerID: UUID?) -> [PrinterActivity] {
        PrinterActivity.activities.filter { $0.attributes.printerID == printerID && isRunning($0) }
    }

    public func startIfNeeded(
        contentState: PrinterAttributes.ContentState,
        printerID: UUID?,
        printerName: String
    ) async {
        guard LiveActivitySettings.isEnabled else { return }
        guard contentState.status == .preparing || contentState.status == .printing else { return }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }

        // Remove the result of the previous print and activities of app versions without printer ID
        for activity in PrinterActivity.activities {
            let id = activity.attributes.printerID
            let isOutdated = id == printerID ? !Self.isRunning(activity) : id == nil
            if isOutdated {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
        }

        let content = ActivityContent(
            state: contentState,
            staleDate: Date.now.addingTimeInterval(staleDuration)
        )
        requestLock.withLock { _ in
            guard Self.running(printerID).isEmpty else { return }
            // Fails without permission, in the background or if too many activities exist
            _ = try? PrinterActivity.request(
                attributes: PrinterAttributes(printerID: printerID, printerName: printerName),
                content: content,
                pushType: nil
            )
        }
    }

    public func update(contentState: PrinterAttributes.ContentState, printerID: UUID?) async {
        let activities = Self.running(printerID)
        guard let activity = activities.first else { return }

        for extra in activities.dropFirst() {
            await extra.end(nil, dismissalPolicy: .immediate)
        }

        // Skip if nothing meaningful changed, unless the activity would soon be shown as outdated
        let shown = activity.content
        if contentState.progress == shown.state.progress,
           contentState.status == shown.state.status,
           contentState.remainingMinutes == shown.state.remainingMinutes,
           let staleDate = shown.staleDate, staleDate.timeIntervalSinceNow > staleDuration / 2
        {
            return
        }

        await activity.update(ActivityContent(
            state: contentState,
            staleDate: Date.now.addingTimeInterval(staleDuration)
        ))
    }

    public func endIfNeeded(contentState: PrinterAttributes.ContentState, printerID: UUID?) async {
        let dismissalPolicy: ActivityUIDismissalPolicy
        switch contentState.status {
        case .completed:
            dismissalPolicy = .after(Date.now.addingTimeInterval(completedDismissalDuration))
        case .cancelled:
            dismissalPolicy = .default
        case .idle:
            dismissalPolicy = .immediate
        case .preparing, .printing, .paused, .issue:
            return
        }

        let content = ActivityContent(state: contentState, staleDate: nil)
        for activity in Self.running(printerID) {
            await activity.end(content, dismissalPolicy: dismissalPolicy)
        }
    }

    public func end(printerID: UUID) async {
        for activity in PrinterActivity.activities where activity.attributes.printerID == printerID {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }

    public func endAll(except printerIDs: [UUID]) async {
        for activity in PrinterActivity.activities {
            if let id = activity.attributes.printerID, printerIDs.contains(id) { continue }
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }
}
