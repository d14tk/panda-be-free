import Networking
import PandaModels
import SwiftUI

/// Filament inventory of the connected Bambuddy server.
struct FilamentView: View {
    @Bindable var viewModel: FilamentViewModel
    @State private var showNewSpool = false

    var body: some View {
        spoolList
            .navigationTitle("Filament")
            .task { await viewModel.load() }
            .sheet(isPresented: $showNewSpool) {
                SpoolEditView(viewModel: viewModel, original: nil)
            }
    }

    // MARK: - List

    private var spoolList: some View {
        List {
            if let message = viewModel.errorMessage {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline)
                    .foregroundStyle(.orange)
            }
            ForEach(viewModel.visibleSpools) { spool in
                NavigationLink(value: BambuddyRoute.spool(spool.id)) {
                    SpoolRow(spool: spool, slot: viewModel.assignment(of: spool.id))
                }
            }
        }
        .overlay {
            if viewModel.visibleSpools.isEmpty, viewModel.errorMessage == nil {
                if !viewModel.hasLoaded {
                    ProgressView()
                } else if !viewModel.search.isEmpty {
                    ContentUnavailableView.search(text: viewModel.search)
                } else {
                    ContentUnavailableView("No Spools", systemImage: "circle.dashed")
                }
            }
        }
        .searchable(text: $viewModel.search)
        .refreshable { await viewModel.load() }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                optionsMenu
                Button("Add Spool", systemImage: "plus") { showNewSpool = true }
            }
        }
    }

    private var optionsMenu: some View {
        Menu("Options", systemImage: "line.3.horizontal.decrease.circle") {
            Picker("Material", selection: $viewModel.material) {
                Text("All Materials").tag(String?.none)
                ForEach(viewModel.materials, id: \.self) { material in
                    Text(verbatim: material).tag(String?.some(material))
                }
            }
            .pickerStyle(.menu)

            Picker("Sort By", selection: $viewModel.sorting) {
                Text("Newest").tag(FilamentViewModel.Sorting.newest)
                Text("Material").tag(FilamentViewModel.Sorting.material)
                Text("Remaining").tag(FilamentViewModel.Sorting.remaining)
            }
            .pickerStyle(.menu)

            Toggle("Show Archived", isOn: $viewModel.showArchived)
        }
    }
}

// MARK: - Row

private struct SpoolRow: View {
    let spool: BambuddySpool
    let slot: BambuddyAssignment?

    var body: some View {
        HStack(spacing: 12) {
            SpoolColorView(rgba: spool.rgba)
                .frame(width: 36, height: 36)

            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: spool.materialName)
                    .font(.headline)
                Text(verbatim: [spool.brand, spool.colorName].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: " \u{00B7} "))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                HStack(spacing: 8) {
                    Text(verbatim: "#\(spool.id)")
                    if let slot {
                        Label {
                            Text(verbatim: [slot.printerName, slot.slotLabel].compactMap(\.self).joined(separator: " "))
                        } icon: {
                            Image(systemName: "printer.fill")
                        }
                    } else if let location = spool.storageLocation, !location.isEmpty {
                        Label {
                            Text(verbatim: location)
                        } icon: {
                            Image(systemName: "mappin")
                        }
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 2) {
                Text(verbatim: "\(Int(spool.remainingWeight.rounded())) g")
                    .font(.subheadline)
                    .fontWeight(.medium)
                Text(verbatim: "\(spool.remainingPercent) %")
                    .font(.caption)
                    .foregroundStyle(spool.isLow ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
            }
            .monospacedDigit()
        }
    }
}

/// Filament color of a spool or slot, crossed out if unknown.
struct SpoolColorView: View {
    let rgba: String?

    var body: some View {
        let color = rgba.flatMap { AMSTray.parseColor(from: $0) }
        Circle()
            .fill(color ?? Color(.systemGray5))
            .overlay {
                Circle().strokeBorder(Color(.systemGray3))
            }
            .overlay {
                if color == nil {
                    Image(systemName: "questionmark")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
    }
}
