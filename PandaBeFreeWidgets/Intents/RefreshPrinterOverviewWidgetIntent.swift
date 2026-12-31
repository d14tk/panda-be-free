import AppIntents
import PandaModels
import WidgetKit

struct RefreshPrinterOverviewWidgetIntent: AppIntent {
    static let title: LocalizedStringResource = "Refresh Printer Overview"
    static let description = IntentDescription("Refreshes the printer overview widget with latest data.")

    /// The reload fetches the printer selected in each widget.
    func perform() async throws -> some IntentResult {
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetKind.printerOverview)
        return .result()
    }
}
