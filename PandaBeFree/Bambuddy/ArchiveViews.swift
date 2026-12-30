import Networking
import SwiftUI

/// All prints known to the server, newest first.
struct ArchiveListView: View {
    let session: BambuddySession

    private static let pageSize = 50

    @State private var archives: [BambuddyArchive] = []
    @State private var search = ""
    @State private var hasMore = false
    @State private var hasLoaded = false
    @State private var errorMessage: String?

    var body: some View {
        List {
            ForEach(archives) { archive in
                NavigationLink(value: BambuddyRoute.archive(archive)) {
                    ArchiveRow(session: session, archive: archive)
                }
            }
            if hasMore {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .task(id: archives.count) { await load(reset: false) }
            }
        }
        .overlay {
            LoadingOverlay(
                isEmpty: archives.isEmpty,
                hasLoaded: hasLoaded,
                errorMessage: errorMessage,
                emptyTitle: "No Prints Found",
                emptyImage: "archivebox"
            )
        }
        .navigationTitle("Archive")
        .searchable(text: $search)
        .refreshable { await load(reset: true) }
        .task(id: search) {
            // Wait for the end of typing
            if !search.isEmpty { try? await Task.sleep(for: .milliseconds(400)) }
            guard !Task.isCancelled else { return }
            await load(reset: true)
        }
    }

    private func load(reset: Bool) async {
        guard let client = session.client else { return }
        let offset = reset ? 0 : archives.count
        let text = search.trimmingCharacters(in: .whitespaces)
        do {
            let page = text.isEmpty
                ? try await client.archives(limit: Self.pageSize, offset: offset)
                : try await client.searchArchives(text, limit: Self.pageSize, offset: offset)
            let known = Set(reset ? [] : archives.map(\.id))
            archives = (reset ? [] : archives) + page.filter { !known.contains($0.id) }
            hasMore = page.count == Self.pageSize
            errorMessage = nil
            hasLoaded = true
        } catch is CancellationError {
            // Replaced by a newer request
        } catch {
            hasMore = false
            errorMessage = error.localizedDescription
        }
    }
}

struct ArchiveRow: View {
    let session: BambuddySession
    let archive: BambuddyArchive

    private var details: String {
        [
            session.printerName(archive.printerId),
            archive.duration.map(BambuddyFormat.duration),
            archive.filamentUsedGrams.map(BambuddyFormat.grams),
        ].compactMap(\.self).joined(separator: " \u{00B7} ")
    }

    var body: some View {
        HStack(spacing: 12) {
            ArchiveThumbnail(session: session, archive: archive)
                .frame(width: 52, height: 52)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: archive.title)
                    .font(.headline)
                    .lineLimit(2)
                Text(verbatim: details)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if let date = archive.date {
                    Text(date, format: .dateTime.day().month().year().hour().minute())
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            VStack(spacing: 6) {
                OutcomeIcon(outcome: archive.outcome)
                if archive.isFavorite == true {
                    Image(systemName: "star.fill")
                        .font(.caption)
                        .foregroundStyle(.yellow)
                }
            }
        }
    }
}

// MARK: - Detail

struct ArchiveDetailView: View {
    @Environment(\.dismiss) private var dismiss
    let session: BambuddySession

    @State private var archive: BambuddyArchive
    @State private var projects: [BambuddyProject] = []
    @State private var showEnqueue = false
    @State private var showDeleteConfirmation = false
    @State private var isWorking = false
    @State private var errorMessage: String?

    init(session: BambuddySession, archive: BambuddyArchive) {
        self.session = session
        _archive = State(initialValue: archive)
    }

    var body: some View {
        List {
            Section {
                ArchiveThumbnail(session: session, archive: archive)
                    .frame(maxWidth: .infinity)
                    .frame(height: 220)
                    .listRowInsets(EdgeInsets())
                HStack {
                    OutcomeIcon(outcome: archive.outcome)
                    Text(verbatim: archive.title)
                        .font(.headline)
                }
                if let reason = archive.failureReason, !reason.isEmpty {
                    Text(verbatim: reason)
                        .foregroundStyle(.orange)
                }
            }

            Section {
                Button("Print Again", systemImage: "printer") { showEnqueue = true }
            } footer: {
                Text("Adds the print to the queue.")
            }

            Section("Details") {
                row("Printer", session.printerName(archive.printerId) ?? archive.slicedForModel)
                if let date = archive.date {
                    LabeledContent("Date") {
                        Text(date, format: .dateTime.day().month().year().hour().minute())
                    }
                }
                row("Duration", archive.duration.map(BambuddyFormat.duration))
                row("Filament", [archive.filamentUsedGrams.map(BambuddyFormat.grams), archive.filamentType].compactMap(\.self).joined(separator: " "))
                row("Layer Height", archive.layerHeight.map { "\($0.formatted()) mm" })
                row("Nozzle", archive.nozzleDiameter.map { "\($0.formatted()) mm" })
                row("Cost", archive.cost.map { $0.formatted(.number.precision(.fractionLength(2))) })
                row("Prints", archive.runCount.map(String.init))
                row("Tags", archive.tags)
                row("Note", archive.notes)
            }

            Section {
                Picker("Project", selection: project) {
                    Text("None").tag(Int?.none)
                    ForEach(projects) { project in
                        Text(verbatim: project.name).tag(Int?.some(project.id))
                    }
                    if let id = archive.projectId, !projects.contains(where: { $0.id == id }) {
                        Text(verbatim: archive.projectName ?? "#\(id)").tag(Int?.some(id))
                    }
                }
            }

            Section {
                Button("Delete from Archive", role: .destructive) { showDeleteConfirmation = true }
            }
        }
        .disabled(isWorking)
        .navigationTitle("Print")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button("Favorite", systemImage: archive.isFavorite == true ? "star.fill" : "star") {
                perform { archive = try await $0.toggleFavorite(archiveID: archive.id) }
            }
        }
        .task {
            projects = await (try? session.client?.projects().filter(\.isActive)) ?? []
        }
        .sheet(isPresented: $showEnqueue) {
            EnqueueView(session: session, archive: archive)
        }
        .confirmationDialog("Delete from Archive?", isPresented: $showDeleteConfirmation, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                perform {
                    try await $0.deleteArchive(id: archive.id)
                    dismiss()
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The print and its file are deleted from the Bambuddy server.")
        }
        .errorAlert($errorMessage)
    }

    private var project: Binding<Int?> {
        Binding {
            archive.projectId
        } set: { id in
            perform { archive = try await $0.setProject(id, archiveID: archive.id) }
        }
    }

    @ViewBuilder
    private func row(_ title: LocalizedStringKey, _ value: String?) -> some View {
        if let value, !value.isEmpty {
            LabeledContent(title) { Text(verbatim: value) }
        }
    }

    private func perform(_ work: @escaping (BambuddyClient) async throws -> Void) {
        guard let client = session.client else { return }
        isWorking = true
        Task {
            do {
                try await work(client)
            } catch {
                errorMessage = error.localizedDescription
            }
            isWorking = false
        }
    }
}

// MARK: - Print Again

private struct EnqueueView: View {
    @Environment(\.dismiss) private var dismiss
    let session: BambuddySession
    let archive: BambuddyArchive

    @State private var printerID: Int?
    @State private var startAutomatically = false
    @State private var isSending = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(verbatim: archive.title)
                    Picker("Printer", selection: $printerID) {
                        Text("Choose").tag(Int?.none)
                        ForEach(session.printers) { printer in
                            Text(verbatim: printer.name).tag(Int?.some(printer.id))
                        }
                    }
                } footer: {
                    if let model = archive.slicedForModel {
                        Text("Sliced for \(model). Only choose a matching printer.")
                    }
                }

                Section {
                    Toggle("Start Automatically", isOn: $startAutomatically)
                } footer: {
                    if startAutomatically {
                        Text("The print starts without further confirmation as soon as the printer is free. Make sure the build plate is empty.")
                            .foregroundStyle(.orange)
                    } else {
                        Text("The print waits in the queue until you start it there.")
                    }
                }

                if let errorMessage {
                    Text(verbatim: errorMessage)
                        .foregroundStyle(.red)
                }
            }
            .navigationTitle("Print Again")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isSending {
                        ProgressView()
                    } else {
                        Button("Add") { send() }
                            .disabled(printerID == nil)
                    }
                }
            }
            .task {
                await session.loadPrinters()
                if printerID == nil, session.printers.contains(where: { $0.id == archive.printerId }) {
                    printerID = archive.printerId
                }
            }
            .interactiveDismissDisabled(isSending)
        }
    }

    private func send() {
        guard let client = session.client, let printerID else { return }
        isSending = true
        Task {
            do {
                _ = try await client.enqueue(archiveID: archive.id, printerID: printerID, startAutomatically: startAutomatically)
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
            isSending = false
        }
    }
}
