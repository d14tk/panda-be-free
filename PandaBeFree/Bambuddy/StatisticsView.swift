import Networking
import SwiftUI

struct StatisticsView: View {
    let session: BambuddySession

    private enum Period: CaseIterable {
        case week, month, year, all

        var title: LocalizedStringKey {
            switch self {
            case .week: "7 Days"
            case .month: "30 Days"
            case .year: "1 Year"
            case .all: "All"
            }
        }

        /// The current day counts as the last one.
        var start: Date? {
            let calendar = Calendar.current
            return switch self {
            case .week: calendar.date(byAdding: .day, value: -6, to: .now)
            case .month: calendar.date(byAdding: .day, value: -29, to: .now)
            case .year: calendar.date(byAdding: .year, value: -1, to: .now)
            case .all: nil
            }
        }
    }

    @State private var period = Period.month
    @State private var statistics: BambuddyStatistics?
    @State private var errorMessage: String?

    var body: some View {
        List {
            Section {
                Picker("Period", selection: $period) {
                    ForEach(Period.allCases, id: \.self) { period in
                        Text(period.title).tag(period)
                    }
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }

            if let statistics {
                content(statistics)
            }
        }
        .overlay {
            LoadingOverlay(
                isEmpty: statistics == nil,
                hasLoaded: false,
                errorMessage: errorMessage,
                emptyTitle: "No Prints Found",
                emptyImage: "chart.bar"
            )
            // The period stays selectable
            .allowsHitTesting(false)
        }
        .navigationTitle("Statistics")
        .refreshable { await load() }
        .task(id: period) { await load() }
    }

    @ViewBuilder
    private func content(_ statistics: BambuddyStatistics) -> some View {
        Section("Prints") {
            row("Total", "\(statistics.totalPrints)")
            row("Completed", "\(statistics.successfulPrints)")
            row("Failed", "\(statistics.failedPrints)")
            row("Cancelled", "\(statistics.cancelledPrints ?? 0)")
            if let rate = statistics.successRate {
                row("Success Rate", rate.formatted(.percent.precision(.fractionLength(0))))
            }
        }

        Section("Consumption") {
            row("Print Time", BambuddyFormat.duration(Int(statistics.totalPrintTimeHours * 3600)))
            row("Filament", kilograms(statistics.totalFilamentGrams))
            row("Material Cost", amount(statistics.totalCost))
            if let energy = statistics.totalEnergyKwh, energy > 0 {
                row("Energy", "\(energy.formatted(.number.precision(.fractionLength(1)))) kWh")
                row("Energy Cost", amount(statistics.totalEnergyCost ?? 0))
            }
        }

        shares("Prints by Material", statistics.filamentTypes)
        shares("Prints by Printer", statistics.printers)
    }

    @ViewBuilder
    private func shares(_ title: LocalizedStringKey, _ entries: [BambuddyStatistics.Entry]) -> some View {
        if let largest = entries.first?.count, largest > 0 {
            Section(title) {
                ForEach(entries) { entry in
                    ProgressView(value: Double(entry.count), total: Double(largest)) {
                        HStack {
                            Text(verbatim: entry.name)
                            Spacer()
                            Text(verbatim: "\(entry.count)")
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }

    private func row(_ title: LocalizedStringKey, _ value: String) -> some View {
        LabeledContent(title) {
            Text(verbatim: value)
                .monospacedDigit()
        }
    }

    private func kilograms(_ grams: Double) -> String {
        grams < 1000 ? BambuddyFormat.grams(grams) : "\((grams / 1000).formatted(.number.precision(.fractionLength(2)))) kg"
    }

    private func amount(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(2)))
    }

    private func load() async {
        guard let client = session.client else { return }
        do {
            statistics = try await client.statistics(from: period.start)
            errorMessage = nil
        } catch is CancellationError {
            // Replaced by another period
        } catch {
            statistics = nil
            errorMessage = error.localizedDescription
        }
    }
}
