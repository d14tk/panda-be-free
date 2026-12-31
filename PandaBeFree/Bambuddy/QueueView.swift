import Networking
import SwiftUI

/// Running and waiting jobs, plus the last finished ones.
struct QueueView: View {
    let session: BambuddySession

    private enum Action: Identifiable {
        case start(BambuddyQueueItem)
        case startAnyway(BambuddyQueueItem, reason: String)
        case cancel(BambuddyQueueItem)
        case stop(BambuddyQueueItem)

        var id: String {
            switch self {
            case let .start(item): "start-\(item.id)"
            case let .startAnyway(item, _): "anyway-\(item.id)"
            case let .cancel(item): "cancel-\(item.id)"
            case let .stop(item): "stop-\(item.id)"
            }
        }
    }

    @State private var items: [BambuddyQueueItem] = []
    @State private var history: [BambuddyQueueItem] = []
    @State private var hasLoaded = false
    @State private var loadError: String?
    @State private var actionError: String?
    @State private var action: Action?
    @State private var isWorking = false
    @State private var editMode = EditMode.inactive

    private var printing: [BambuddyQueueItem] {
        items.filter { $0.outcome == .printing }
    }

    private var waiting: [BambuddyQueueItem] {
        items.filter { $0.outcome == .waiting }
    }

    var body: some View {
        List {
            if !printing.isEmpty {
                Section("Printing") {
                    ForEach(printing) { item in
                        QueueRow(item: item)
                            .swipeActions {
                                Button("Stop", role: .destructive) { action = .stop(item) }
                            }
                            .contextMenu {
                                Button("Stop Print", systemImage: "stop.fill", role: .destructive) { action = .stop(item) }
                            }
                    }
                }
            }
            if !waiting.isEmpty {
                Section("Waiting") {
                    ForEach(waiting) { item in
                        waitingRow(item)
                    }
                    .onMove(perform: move)
                }
            }
            if !history.isEmpty {
                Section("Finished") {
                    ForEach(history) { QueueRow(item: $0) }
                }
            }
        }
        .overlay {
            LoadingOverlay(
                isEmpty: items.isEmpty && history.isEmpty,
                hasLoaded: hasLoaded,
                errorMessage: loadError,
                emptyTitle: "Queue Is Empty",
                emptyImage: "list.number"
            )
        }
        .disabled(isWorking)
        .navigationTitle("Print Queue")
        .toolbar {
            if waiting.count > 1 { EditButton() }
        }
        .environment(\.editMode, $editMode)
        .refreshable { await load() }
        .task {
            while !Task.isCancelled {
                // Reloading would interrupt sorting
                if editMode == .inactive, !isWorking { await load() }
                try? await Task.sleep(for: .seconds(10))
            }
        }
        .confirmationDialog(
            title,
            isPresented: Binding(get: { action != nil }, set: { if !$0 { action = nil } }),
            titleVisibility: .visible,
            presenting: action,
            actions: buttons,
            message: message
        )
        .errorAlert($actionError)
    }

    private func waitingRow(_ item: BambuddyQueueItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            QueueRow(item: item)
            if item.needsRelease {
                Button("Start Print", systemImage: "play.fill") { action = .start(item) }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        }
        .swipeActions {
            Button("Remove", role: .destructive) { action = .cancel(item) }
        }
        .contextMenu {
            Button("Remove from Queue", systemImage: "trash", role: .destructive) { action = .cancel(item) }
        }
    }

    // MARK: - Confirmation

    private var title: LocalizedStringKey {
        switch action {
        case .start: "Start Print?"
        case .startAnyway: "Start Anyway?"
        case .cancel: "Remove from Queue?"
        case .stop: "Stop Print?"
        case nil: ""
        }
    }

    @ViewBuilder
    private func buttons(_ action: Action) -> some View {
        switch action {
        case let .start(item):
            Button("Start Print") { start(item, skipFilamentCheck: false) }
        case let .startAnyway(item, _):
            Button("Start Anyway", role: .destructive) { start(item, skipFilamentCheck: true) }
        case let .cancel(item):
            Button("Remove", role: .destructive) { perform { try await $0.cancelQueueItem(id: item.id) } }
        case let .stop(item):
            Button("Stop Print", role: .destructive) { perform { try await $0.stopQueueItem(id: item.id) } }
        }
        Button("Cancel", role: .cancel) {}
    }

    @ViewBuilder
    private func message(_ action: Action) -> some View {
        switch action {
        case let .start(item):
            Text("\(item.title) starts on \(item.printer ?? "?") as soon as the printer is free. Make sure the build plate is empty.")
        case let .startAnyway(item, reason):
            Text("The filament for \(item.title) is missing or not sufficient. Server: \(reason)")
        case let .cancel(item):
            Text(verbatim: item.title)
        case let .stop(item):
            Text("\(item.title) is stopped on \(item.printer ?? "?"). This can't be undone.")
        }
    }

    // MARK: - Actions

    private func load() async {
        guard let client = session.client else { return }
        do {
            async let items = client.queue()
            async let history = client.queueHistory(limit: 20)
            self.items = try await items
            self.history = try await history
            loadError = nil
            hasLoaded = true
        } catch is CancellationError {
            // The view disappeared
        } catch {
            loadError = error.localizedDescription
        }
    }

    private func start(_ item: BambuddyQueueItem, skipFilamentCheck: Bool) {
        guard let client = session.client else { return }
        isWorking = true
        Task {
            do {
                try await client.startQueueItem(id: item.id, skipFilamentCheck: skipFilamentCheck)
            } catch let BambuddyError.conflict(reason) where !skipFilamentCheck {
                action = .startAnyway(item, reason: reason)
            } catch {
                actionError = error.localizedDescription
            }
            isWorking = false
            await load()
        }
    }

    private func perform(_ work: @escaping (BambuddyClient) async throws -> Void) {
        guard let client = session.client else { return }
        isWorking = true
        Task {
            do {
                try await work(client)
            } catch {
                actionError = error.localizedDescription
            }
            isWorking = false
            await load()
        }
    }

    private func move(from source: IndexSet, to destination: Int) {
        var order = waiting
        order.move(fromOffsets: source, toOffset: destination)
        items = printing + order
        perform { try await $0.reorderQueue(order) }
    }
}

private struct QueueRow: View {
    let item: BambuddyQueueItem

    private var details: String {
        [
            item.printer,
            item.printTimeSeconds.map(BambuddyFormat.duration),
            item.filamentUsedGrams.map(BambuddyFormat.grams),
            item.filamentType,
        ].compactMap(\.self).joined(separator: " \u{00B7} ")
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            OutcomeIcon(outcome: item.outcome)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: item.title)
                    .font(.headline)
                    .lineLimit(2)
                Text(verbatim: details)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if item.outcome == .waiting, let date = item.scheduledDate {
                    Label {
                        Text(date, format: .dateTime.weekday().day().month().hour().minute())
                    } icon: {
                        Image(systemName: "calendar")
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                if let reason = item.errorMessage ?? item.waitingReason, !reason.isEmpty {
                    Text(verbatim: reason)
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
        }
    }
}
