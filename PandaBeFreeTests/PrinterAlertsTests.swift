import Foundation
import PandaModels
@testable import PandaNotifications
import Testing

@Suite("Alerts of several printers")
struct PrinterAlertsTests {
    private final class Scheduler: NotificationScheduling, @unchecked Sendable {
        private(set) var scheduled: [(id: String, title: String)] = []
        private(set) var cancelledPrefixes: [String] = []

        func schedule(identifier: String, title: String, body _: String, fireDate _: Date) async {
            scheduled.append((identifier, title))
        }

        func cancel(identifier _: String) async {}

        func cancelAll(withPrefix prefix: String) async {
            cancelledPrefixes.append(prefix)
        }

        func requestAuthorization() async -> Bool {
            true
        }

        func authorizationStatus() async -> NotificationAuthStatus {
            .authorized
        }
    }

    private let scheduler = Scheduler()
    private let activities = MockLiveActivityManager()

    private var alerts: PrinterAlerts {
        PrinterAlerts(scheduler: scheduler, activities: activities)
    }

    private func printing() -> PrinterStateSnapshot {
        let state = PrinterState()
        var payload = PandaMQTTPayload()
        payload.gcodeState = "RUNNING"
        payload.mcRemainingTime = 30
        payload.layerNum = 5
        state.apply(payload)
        return PrinterStateSnapshot(from: state)
    }

    @Test("Each printer has its own Live Activity and notification")
    func severalPrinters() async {
        let first = PrinterProfile(name: "H2C", ip: "10.0.0.1", accessCode: "1")
        let second = PrinterProfile(name: "H3C", ip: "10.0.0.2", accessCode: "2")
        await alerts.handle(printing(), of: first, canStart: true)
        await alerts.handle(printing(), of: second, canStart: true)

        #expect(activities.startCalls.map(\.printerID) == [first.id, second.id])
        #expect(activities.startCalls.map(\.printerName) == ["H2C", "H3C"])
        #expect(scheduler.scheduled.map(\.id) == [first, second].map { "\($0.id.uuidString).panda.print.finished" })
        #expect(scheduler.scheduled.map { $0.title.prefix(4) } == ["H2C:", "H3C:"])
    }

    @Test("A deselected printer loses its Live Activity and notifications")
    func deselectedPrinter() async {
        var printer = PrinterProfile(name: "H2C", ip: "10.0.0.1", accessCode: "1")
        printer.showsAlerts = false
        await alerts.handle(printing(), of: printer, canStart: true)

        #expect(activities.startCalls.isEmpty)
        #expect(activities.endedPrinters == [printer.id])
        #expect(scheduler.scheduled.isEmpty)
        #expect(scheduler.cancelledPrefixes == [printer.id.uuidString])
    }

    @Test("Live Activities only start while the app is open")
    func background() async {
        let printer = PrinterProfile(name: "H2C", ip: "10.0.0.1", accessCode: "1")
        await alerts.handle(printing(), of: printer, canStart: false)
        #expect(activities.startCalls.isEmpty)
        #expect(activities.updateCalls.count == 1)
    }

    @Test("The selection is saved, printers of older versions are selected")
    func storedSelection() throws {
        let old = #"{"id": "6F9619FF-8B86-D011-B42D-00C04FC964FF", "name": "A", "ip": "1", "accessCode": "2", "serial": ""}"#
        var printer = try JSONDecoder().decode(PrinterProfile.self, from: Data(old.utf8))
        #expect(printer.showsAlerts)
        printer.showsAlerts = false
        let stored = try JSONDecoder().decode(PrinterProfile.self, from: JSONEncoder().encode(printer))
        #expect(!stored.showsAlerts)
        #expect(stored == printer)
    }
}
