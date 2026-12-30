import AppIntents
import PandaModels
import WidgetKit

/// A saved printer, selectable in the widget configuration.
struct PrinterEntity: AppEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Printer")
    static let defaultQuery = PrinterEntityQuery()

    let id: UUID
    let name: String

    init(_ printer: PrinterProfile) {
        id = printer.id
        name = printer.displayName
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)")
    }
}

struct PrinterEntityQuery: EntityQuery {
    func entities(for identifiers: [UUID]) async throws -> [PrinterEntity] {
        SharedSettings.printers.filter { identifiers.contains($0.id) }.map(PrinterEntity.init)
    }

    func suggestedEntities() async throws -> [PrinterEntity] {
        SharedSettings.printers.map(PrinterEntity.init)
    }
}

struct SelectPrinterIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Select Printer"
    static let description = IntentDescription("Without a selection the widget shows the active printer of the app.")

    @Parameter(title: "Printer")
    var printer: PrinterEntity?

    /// Selected printer, or the active one if none is selected or it was removed.
    var profile: PrinterProfile? {
        if let id = printer?.id, let selected = SharedSettings.printers.first(where: { $0.id == id }) {
            return selected
        }
        return SharedSettings.selectedPrinter
    }
}
