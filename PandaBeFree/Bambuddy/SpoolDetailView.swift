import Networking
import PandaModels
import SwiftUI

struct SpoolDetailView: View {
    @Environment(\.dismiss) private var dismiss
    let viewModel: FilamentViewModel
    let spoolID: Int

    @State private var usage: [BambuddySpoolUsage] = []
    @State private var showEdit = false
    @State private var showAssign = false
    @State private var showLabel = false
    @State private var showDeleteConfirmation = false
    @State private var isWorking = false
    @State private var errorMessage: String?

    var body: some View {
        Group {
            if let spool = viewModel.spool(id: spoolID) {
                content(spool)
            } else if viewModel.hasLoaded {
                ContentUnavailableView(
                    "Spool Not Found",
                    systemImage: "circle.dashed",
                    description: Text("There is no spool #\(spoolID) on this server.")
                )
            } else {
                ProgressView()
            }
        }
        .navigationTitle(Text(verbatim: "#\(spoolID)"))
        .navigationBarTitleDisplayMode(.inline)
        .task {
            // A scanned spool may have been added after the list was loaded
            if viewModel.spool(id: spoolID) == nil { await viewModel.load() }
            if let client = viewModel.client {
                usage = await (try? client.usage(spoolID: spoolID)) ?? []
            }
        }
        .errorAlert($errorMessage)
    }

    private func content(_ spool: BambuddySpool) -> some View {
        List {
            Section {
                HStack(spacing: 16) {
                    SpoolColorView(rgba: spool.rgba)
                        .frame(width: 56, height: 56)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: spool.materialName)
                            .font(.title3)
                            .fontWeight(.semibold)
                        if let brand = spool.brand, !brand.isEmpty {
                            Text(verbatim: brand)
                                .foregroundStyle(.secondary)
                        }
                        if let color = spool.colorName, !color.isEmpty {
                            Text(verbatim: color)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Remaining")
                        Spacer()
                        Text(verbatim: "\(Int(spool.remainingWeight.rounded())) / \(spool.labelWeight ?? 0) g")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    ProgressView(value: Double(spool.remainingPercent), total: 100)
                        .tint(spool.isLow ? .red : .accentColor)
                }
            }

            assignmentSection(spool)

            Section {
                Button("Print Label", systemImage: "printer") { showLabel = true }
            }

            Section("Details") {
                row("Storage Location", spool.storageLocation)
                row("Empty Spool Weight", spool.coreWeight.map { "\($0) g" })
                row("Cost per kg", spool.costPerKg.map { $0.formatted(.number.precision(.fractionLength(2))) })
                row("Note", spool.note)
                LabeledContent("RFID Tag") {
                    spool.hasTag ? Text("Linked") : Text("None")
                }
            }

            if !usage.isEmpty {
                Section("Usage") {
                    ForEach(usage) { entry in
                        HStack {
                            VStack(alignment: .leading) {
                                if let name = entry.printName, !name.isEmpty {
                                    Text(verbatim: name)
                                        .lineLimit(1)
                                } else {
                                    Text("Unknown Print")
                                }
                                if let date = entry.date {
                                    Text(date, format: .dateTime.day().month().year().hour().minute())
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            Text(verbatim: "\(entry.weightUsed.formatted(.number.precision(.fractionLength(0...1)))) g")
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }

            Section {
                if spool.isArchived {
                    Button("Restore Spool") {
                        perform { try await viewModel.setArchived(false, spool: spool) }
                    }
                } else {
                    Button("Archive Spool") {
                        perform { try await viewModel.setArchived(true, spool: spool) }
                    }
                }
                Button("Delete Spool", role: .destructive) {
                    showDeleteConfirmation = true
                }
            }
        }
        .disabled(isWorking)
        .refreshable { await viewModel.load() }
        .toolbar {
            Button("Edit") { showEdit = true }
        }
        .sheet(isPresented: $showEdit) {
            SpoolEditView(viewModel: viewModel, original: spool)
        }
        .sheet(isPresented: $showLabel) {
            if let url = viewModel.serverURL {
                LabelPrintView(label: SpoolLabel(spool: spool, serverURL: url))
            }
        }
        .sheet(isPresented: $showAssign) {
            SlotPickerView(viewModel: viewModel, spool: spool)
        }
        .confirmationDialog("Delete Spool?", isPresented: $showDeleteConfirmation, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                perform {
                    try await viewModel.delete(spool)
                    dismiss()
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The spool is deleted from the Bambuddy server. Archive it instead to keep its history.")
        }
    }

    // MARK: - Assignment

    private func assignmentSection(_ spool: BambuddySpool) -> some View {
        Section {
            if let assignment = viewModel.assignment(of: spool.id) {
                LabeledContent(assignment.printerName ?? String(localized: "Printer")) {
                    Text(verbatim: assignment.slotLabel)
                }
                Button("Change Slot") { showAssign = true }
                Button("Remove from Slot", role: .destructive) {
                    perform { try await viewModel.unassign(assignment) }
                }
            } else if !spool.isArchived {
                Button("Assign to AMS Slot", systemImage: "tray.and.arrow.down") { showAssign = true }
            }
        } header: {
            Text("AMS Slot")
        }
    }

    @ViewBuilder
    private func row(_ title: LocalizedStringKey, _ value: String?) -> some View {
        if let value, !value.isEmpty {
            LabeledContent(title) { Text(verbatim: value) }
        }
    }

    private func perform(_ action: @escaping () async throws -> Void) {
        isWorking = true
        Task {
            do {
                try await action()
            } catch {
                errorMessage = error.localizedDescription
            }
            isWorking = false
        }
    }
}

// MARK: - Slot Picker

/// Choose printer and slot for a spool.
private struct SlotPickerView: View {
    @Environment(\.dismiss) private var dismiss
    let viewModel: FilamentViewModel
    let spool: BambuddySpool

    private struct PrinterSlots: Identifiable {
        let printer: BambuddyPrinter
        let slots: [BambuddySlot]

        var id: Int {
            printer.id
        }
    }

    @State private var printers: [PrinterSlots]?
    @State private var isAssigning = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            List {
                if let errorMessage {
                    Text(verbatim: errorMessage)
                        .foregroundStyle(.red)
                }
                ForEach(printers ?? []) { entry in
                    Section(entry.printer.name) {
                        if entry.slots.isEmpty {
                            Text("Printer offline or no slots found.")
                                .foregroundStyle(.secondary)
                        }
                        ForEach(entry.slots) { slot in
                            Button { assign(slot, entry.printer) } label: { label(slot, printerID: entry.printer.id) }
                                .foregroundStyle(.primary)
                        }
                    }
                }
            }
            .overlay {
                if printers == nil, errorMessage == nil { ProgressView() }
            }
            .disabled(isAssigning)
            .navigationTitle("Assign to AMS Slot")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .task { await load() }
        }
    }

    private func label(_ slot: BambuddySlot, printerID: Int) -> some View {
        let assigned = viewModel.assignments.first {
            $0.printerId == printerID && $0.amsId == slot.amsId && $0.trayId == slot.trayId
        }
        return HStack(spacing: 12) {
            Text(verbatim: slot.label)
                .fontWeight(.semibold)
                .frame(minWidth: 44, alignment: .leading)
            SpoolColorView(rgba: slot.color)
                .frame(width: 24, height: 24)
            if let material = slot.material {
                Text(verbatim: material)
            } else {
                Text("Empty")
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if let assigned {
                Text(verbatim: "#\(assigned.spoolId)")
                    .foregroundStyle(.secondary)
                if assigned.spoolId == spool.id {
                    Image(systemName: "checkmark")
                        .foregroundStyle(.tint)
                }
            }
        }
        .contentShape(.rect)
    }

    private func load() async {
        guard let client = viewModel.client else { return }
        do {
            var result: [PrinterSlots] = []
            for printer in try await client.printers() {
                let status = try? await client.status(printerID: printer.id)
                result.append(PrinterSlots(printer: printer, slots: status?.slots ?? []))
            }
            printers = result
        } catch is CancellationError {
            // The sheet was closed
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func assign(_ slot: BambuddySlot, _ printer: BambuddyPrinter) {
        isAssigning = true
        Task {
            do {
                _ = try await viewModel.assign(spool, to: slot, of: printer)
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
            isAssigning = false
        }
    }
}
