import AppIntents
import Networking
import PandaModels
import WidgetKit

struct ToggleLightIntent: AppIntent {
    static let title: LocalizedStringResource = "Toggle Light"
    static let description = IntentDescription("Toggles the printer's chamber light on or off.")

    @Parameter(title: "Printer ID")
    var printerID: String

    init() {}

    init(printerID: UUID) {
        self.printerID = printerID.uuidString
    }

    func perform() async throws -> some IntentResult {
        guard let printer = SharedSettings.printers.first(where: { $0.id.uuidString == printerID }) else {
            return .result()
        }

        let cache = WidgetPrinterCache(printerID: printer.id)
        let currentState = cache.state?.chamberLightOn ?? false
        let newState = !currentState

        // Update cached state so widgets reflect the change immediately
        if var snapshot = cache.state {
            snapshot.chamberLightOn = newState
            cache.state = snapshot
        }

        try? await WidgetMQTTService.sendCommand(
            .chamberLight(on: newState),
            ip: printer.ip,
            accessCode: printer.accessCode,
            serial: printer.serial
        )

        WidgetCenter.shared.reloadTimelines(ofKind: WidgetKind.camera)
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetKind.printerOverview)
        return .result()
    }
}
