import Networking
import SwiftUI

/// Printers the server offers to slicers. An API key may read them, but not change them.
struct VirtualPrinterListView: View {
    let session: BambuddySession

    @State private var printers: [BambuddyVirtualPrinter] = []
    @State private var hasLoaded = false
    @State private var errorMessage: String?

    var body: some View {
        List {
            if !printers.isEmpty {
                Section {
                    ForEach(printers) { printer in
                        NavigationLink(value: BambuddyRoute.virtualPrinter(printer)) {
                            row(printer)
                        }
                    }
                } footer: {
                    Text("Bambuddy only allows changes to virtual printers in its web interface.")
                }
            }
        }
        .overlay {
            LoadingOverlay(
                isEmpty: printers.isEmpty,
                hasLoaded: hasLoaded,
                errorMessage: errorMessage,
                emptyTitle: "No Virtual Printers",
                emptyImage: "printer.dotmatrix"
            )
        }
        .navigationTitle("Virtual Printers")
        .refreshable { await load() }
        .task { await load() }
    }

    private func row(_ printer: BambuddyVirtualPrinter) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: printer.name)
                .font(.headline)
            HStack(spacing: 6) {
                VirtualPrinterState(printer: printer)
                Text(verbatim: "\u{00B7}")
                Text(VirtualPrinterMode.title(printer.mode))
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
            if let address = printer.address {
                Text(verbatim: address)
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func load() async {
        guard let client = session.client else { return }
        do {
            printers = try await client.virtualPrinters()
            errorMessage = nil
            hasLoaded = true
        } catch is CancellationError {
            // The view disappeared
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private struct VirtualPrinterState: View {
    let printer: BambuddyVirtualPrinter

    var body: some View {
        if printer.status.running {
            Text("Running").foregroundStyle(.green)
        } else if printer.enabled {
            Text("Not Running").foregroundStyle(.red)
        } else {
            Text("Disabled")
        }
    }
}

private enum VirtualPrinterMode {
    static func title(_ mode: String) -> LocalizedStringKey {
        switch mode {
        case "library", "immediate", "archive": "Save to Library"
        case "review": "Save for Review"
        case "queue", "print_queue": "Add to Queue"
        case "proxy": "Forward to Printer"
        default: "Unknown"
        }
    }
}

struct VirtualPrinterDetailView: View {
    let session: BambuddySession
    let printer: BambuddyVirtualPrinter

    @State private var diagnostic: BambuddyDiagnostic?
    @State private var isChecking = false
    @State private var errorMessage: String?

    var body: some View {
        List {
            Section {
                LabeledContent("Status") { VirtualPrinterState(printer: printer) }
                LabeledContent("Mode") { Text(VirtualPrinterMode.title(printer.mode)) }
                row("Forwards To", session.printerName(printer.targetPrinterId))
                row("Model", printer.modelName)
                if let pending = printer.status.pendingFiles, pending > 0 {
                    row("Pending Files", String(pending))
                }
            }

            Section("Slicer Connection") {
                row("Address", printer.address)
                row("Serial Number", printer.serial)
            }

            Section("Diagnosis") {
                ForEach(diagnostic?.checks.filter { $0.status != "skip" } ?? []) { check in
                    HStack {
                        Text(title(check.id))
                        Spacer()
                        icon(check.status)
                    }
                }
                Button {
                    Task { await diagnose() }
                } label: {
                    HStack {
                        Text("Check Connection")
                        if isChecking {
                            Spacer()
                            ProgressView()
                        }
                    }
                }
                .disabled(isChecking)
            }
        }
        .navigationTitle(Text(verbatim: printer.name))
        .navigationBarTitleDisplayMode(.inline)
        .task { await session.loadPrinters() }
        .errorAlert($errorMessage)
    }

    @ViewBuilder
    private func row(_ title: LocalizedStringKey, _ value: String?) -> some View {
        if let value, !value.isEmpty {
            LabeledContent(title) {
                Text(verbatim: value)
                    .textSelection(.enabled)
            }
        }
    }

    private func title(_ check: String) -> LocalizedStringKey {
        switch check {
        case "enabled": "Enabled"
        case "running": "Running"
        case "bind_interface": "Network Interface"
        case "access_code": "Access Code"
        case "target_printer": "Target Printer Reachable"
        case "port_ftps": "File Transfer (FTPS)"
        case "port_mqtt": "Control (MQTT)"
        case "port_bind": "Slicer Pairing"
        case "privileged_ports": "Privileged Ports"
        case "certificate": "Certificate"
        case "slicer_trust": "Slicer Trusts Certificate"
        default: LocalizedStringKey(check)
        }
    }

    @ViewBuilder
    private func icon(_ status: String) -> some View {
        switch status {
        case "pass":
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .accessibilityLabel("OK")
        case "warn":
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .accessibilityLabel("Warning")
        default:
            Image(systemName: "xmark.octagon.fill")
                .foregroundStyle(.red)
                .accessibilityLabel("Failed")
        }
    }

    private func diagnose() async {
        guard let client = session.client else { return }
        isChecking = true
        do {
            diagnostic = try await client.diagnose(virtualPrinterID: printer.id)
        } catch is CancellationError {
            // The view disappeared
        } catch {
            errorMessage = error.localizedDescription
        }
        isChecking = false
    }
}
