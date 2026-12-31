import Networking
import SwiftUI

/// Maintenance tasks of all printers, due ones first.
struct MaintenanceView: View {
    let session: BambuddySession

    @State private var printers: [BambuddyPrinterMaintenance] = []
    @State private var selected: BambuddyMaintenanceItem?
    @State private var hasLoaded = false
    @State private var errorMessage: String?

    var body: some View {
        List {
            ForEach(printers) { printer in
                Section {
                    ForEach(printer.sortedItems) { item in
                        Button { selected = item } label: { MaintenanceRow(item: item) }
                            .foregroundStyle(.primary)
                    }
                } header: {
                    HStack {
                        Text(verbatim: printer.printerName)
                        Spacer()
                        if printer.dueCount > 0 {
                            Text("\(printer.dueCount) due")
                                .foregroundStyle(.red)
                        }
                    }
                } footer: {
                    Text("Print hours: \(printer.totalPrintHours.formatted(.number.precision(.fractionLength(0))))")
                }
            }
        }
        .overlay {
            LoadingOverlay(
                isEmpty: printers.isEmpty,
                hasLoaded: hasLoaded,
                errorMessage: errorMessage,
                emptyTitle: "No Maintenance Tasks",
                emptyImage: "wrench.and.screwdriver"
            )
        }
        .navigationTitle("Maintenance")
        .refreshable { await load() }
        .task { await load() }
        .sheet(item: $selected, onDismiss: { Task { await load() } }) { item in
            MaintenanceDetailView(session: session, item: item)
        }
    }

    private func load() async {
        guard let client = session.client else { return }
        do {
            printers = try await client.maintenance()
            errorMessage = nil
            hasLoaded = true
        } catch is CancellationError {
            // The view disappeared
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private extension BambuddyMaintenanceItem {
    /// The server only has English names for its own tasks.
    var localizedName: String {
        Bundle.main.localizedString(forKey: name, value: name, table: nil)
    }

    var color: Color {
        if !enabled { return .secondary }
        if isDue { return .red }
        return isWarning ? .orange : .green
    }

    func text(_ value: Double) -> String {
        let number = value.formatted(.number.precision(.fractionLength(0)))
        return switch unit {
        case .hours: String(localized: "\(number) print hours")
        case .days: String(localized: "\(number) days")
        case .prints: String(localized: "\(number) prints")
        case .grams: "\(number) g"
        }
    }

    var state: String {
        if !enabled { return String(localized: "Not monitored") }
        if isDue, lastPerformedAt == nil { return String(localized: "Due, never performed") }
        if isDue { return String(localized: "Overdue by \(text(-remaining))") }
        return String(localized: "Due in \(text(remaining))")
    }
}

private struct MaintenanceRow: View {
    let item: BambuddyMaintenanceItem

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: item.localizedName)
            if item.enabled {
                ProgressView(value: item.progress)
                    .tint(item.color)
            }
            Text(verbatim: item.state)
                .font(.caption)
                .foregroundStyle(item.color == .green ? .secondary : item.color)
        }
        .contentShape(Rectangle())
    }
}

private struct MaintenanceDetailView: View {
    @Environment(\.dismiss) private var dismiss
    let session: BambuddySession
    let item: BambuddyMaintenanceItem

    @State private var history: [BambuddyMaintenanceRecord] = []
    @State private var notes = ""
    @State private var showConfirmation = false
    @State private var isWorking = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Status") { Text(verbatim: item.state) }
                    LabeledContent("Interval") { Text(verbatim: item.text(item.interval)) }
                    if let date = item.lastPerformed {
                        LabeledContent("Last Performed") {
                            Text(date, format: .dateTime.day().month().year())
                        }
                    }
                    if let link = item.wikiUrl.flatMap(URL.init(string:)) {
                        Link("Open Instructions", destination: link)
                    }
                }

                if item.enabled {
                    Section {
                        TextField("Note", text: $notes, axis: .vertical)
                        Button("Mark as Done", systemImage: "checkmark.circle") { showConfirmation = true }
                    }
                }

                Section {
                    Button(item.enabled ? "Stop Monitoring" : "Start Monitoring") {
                        perform { try await $0.setMaintenanceEnabled(!item.enabled, itemID: item.id) }
                    }
                }

                if !history.isEmpty {
                    Section("History") {
                        ForEach(history) { record in
                            VStack(alignment: .leading, spacing: 2) {
                                if let date = record.date {
                                    Text(date, format: .dateTime.day().month().year().hour().minute())
                                }
                                if let notes = record.notes, !notes.isEmpty {
                                    Text(verbatim: notes)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
            .disabled(isWorking)
            .navigationTitle(Text(verbatim: item.localizedName))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
            .task {
                history = await (try? session.client?.maintenanceHistory(itemID: item.id)) ?? []
            }
            .confirmationDialog("Mark as Done?", isPresented: $showConfirmation, titleVisibility: .visible) {
                Button("Mark as Done") {
                    perform {
                        try await $0.performMaintenance(
                            itemID: item.id,
                            notes: notes.trimmingCharacters(in: .whitespacesAndNewlines)
                        )
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("The counter of this task starts again from zero.")
            }
            .errorAlert($errorMessage)
        }
    }

    private func perform(_ work: @escaping (BambuddyClient) async throws -> Void) {
        guard let client = session.client else { return }
        isWorking = true
        Task {
            do {
                try await work(client)
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
            isWorking = false
        }
    }
}
