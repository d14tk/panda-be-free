import PandaModels
import PandaNotifications
import SwiftUI

/// Selects the printers that show a Live Activity and send notifications.
struct AlertPrinterToggles: View {
    @State private var printers = SharedSettings.printers

    var body: some View {
        ForEach(printers) { printer in
            Toggle(isOn: binding(for: printer)) {
                Text(verbatim: printer.displayName)
            }
        }
        .onAppear { printers = SharedSettings.printers }
    }

    private func binding(for printer: PrinterProfile) -> Binding<Bool> {
        Binding {
            printer.showsAlerts
        } set: { isOn in
            var changed = printer
            changed.showsAlerts = isOn
            SharedSettings.updatePrinter(changed)
            printers = SharedSettings.printers
            Task {
                // The printer of the dashboard follows with its next message
                if isOn {
                    await PrinterMonitor.refreshOthers(canStart: true)
                } else {
                    await PrinterAlerts.shared.remove(printerID: changed.id)
                }
            }
        }
    }
}
