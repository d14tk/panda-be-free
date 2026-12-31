import Foundation
import PandaModels
import PandaNotifications

final class MockLiveActivityManager: LiveActivityManaging, @unchecked Sendable {
    private(set) var startCalls: [(contentState: PrinterAttributes.ContentState, printerID: UUID?, printerName: String)] = []
    private(set) var updateCalls: [PrinterAttributes.ContentState] = []
    private(set) var endCalls: [PrinterAttributes.ContentState] = []
    var activeOverride = false

    var isActivityActive: Bool {
        activeOverride
    }

    func startIfNeeded(contentState: PrinterAttributes.ContentState, printerID: UUID?, printerName: String) async {
        startCalls.append((contentState: contentState, printerID: printerID, printerName: printerName))
    }

    func update(contentState: PrinterAttributes.ContentState, printerID _: UUID?) async {
        updateCalls.append(contentState)
    }

    func endIfNeeded(contentState: PrinterAttributes.ContentState, printerID _: UUID?) async {
        endCalls.append(contentState)
    }

    private(set) var endedPrinters: [UUID] = []

    func end(printerID: UUID) async {
        endedPrinters.append(printerID)
    }

    func endAll(except _: [UUID]) async {}

    func reset() {
        startCalls.removeAll()
        updateCalls.removeAll()
        endCalls.removeAll()
    }
}
