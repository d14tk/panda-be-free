import AppIntents
import PandaModels
import WidgetKit

struct RefreshPrintStateWidgetIntent: AppIntent {
    static let title: LocalizedStringResource = "Refresh Print Status"
    static let description = IntentDescription("Refreshes the print status widget with latest data.")

    /// The reload fetches the printer selected in each widget.
    func perform() async throws -> some IntentResult {
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetKind.printState)
        return .result()
    }
}

struct RefreshAMSWidgetIntent: AppIntent {
    static let title: LocalizedStringResource = "Refresh AMS"
    static let description = IntentDescription("Refreshes the AMS widget with latest data.")

    /// The reload fetches the printer selected in each widget.
    func perform() async throws -> some IntentResult {
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetKind.ams)
        return .result()
    }
}
