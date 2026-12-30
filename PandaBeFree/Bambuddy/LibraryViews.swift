import Networking
import SwiftUI

/// Folders and files of the model library. Without a folder it shows the top level.
struct LibraryView: View {
    let session: BambuddySession
    var folder: BambuddyFolder?

    @State private var topFolders: [BambuddyFolder] = []
    @State private var files: [BambuddyFile] = []
    /// Files of all folders, loaded for the first search
    @State private var allFiles: [BambuddyFile]?
    @State private var search = ""
    @State private var hasLoaded = false
    @State private var errorMessage: String?

    private var isSearching: Bool {
        !search.isEmpty
    }

    private var folders: [BambuddyFolder] {
        isSearching ? [] : folder?.children ?? topFolders
    }

    private var visibleFiles: [BambuddyFile] {
        guard isSearching else { return files }
        return (allFiles ?? []).filter {
            $0.filename.localizedCaseInsensitiveContains(search) || $0.title.localizedCaseInsensitiveContains(search)
        }
    }

    var body: some View {
        List {
            if !folders.isEmpty {
                Section("Folders") {
                    ForEach(folders) { folder in
                        NavigationLink(value: BambuddyRoute.folder(folder)) {
                            Label {
                                HStack {
                                    Text(verbatim: folder.name)
                                    Spacer()
                                    Text(verbatim: "\(folder.fileCount ?? 0)")
                                        .foregroundStyle(.secondary)
                                }
                            } icon: {
                                Image(systemName: "folder.fill")
                            }
                        }
                    }
                }
            }
            if !visibleFiles.isEmpty {
                Section("Files") {
                    ForEach(visibleFiles) { file in
                        NavigationLink(value: BambuddyRoute.file(file)) {
                            FileRow(session: session, file: file)
                        }
                    }
                }
            }
        }
        .overlay {
            LoadingOverlay(
                isEmpty: folders.isEmpty && visibleFiles.isEmpty,
                hasLoaded: isSearching ? allFiles != nil : hasLoaded,
                errorMessage: errorMessage,
                emptyTitle: "No Models Found",
                emptyImage: "cube"
            )
        }
        .navigationTitle(folder.map { Text(verbatim: $0.name) } ?? Text("Models"))
        .searchable(text: $search, prompt: "Search All Folders")
        .refreshable { await load() }
        .task { await load() }
        .task(id: isSearching) {
            if isSearching, allFiles == nil { await loadAllFiles() }
        }
    }

    private func load() async {
        guard let client = session.client else { return }
        do {
            if folder == nil { topFolders = try await client.folders() }
            files = try await client.files(folderID: folder?.id)
            if allFiles != nil { allFiles = try await client.allFiles() }
            errorMessage = nil
            hasLoaded = true
        } catch is CancellationError {
            // The view disappeared
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func loadAllFiles() async {
        guard let client = session.client else { return }
        do {
            allFiles = try await client.allFiles()
            errorMessage = nil
        } catch is CancellationError {
            // The search was closed
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private struct FileRow: View {
    let session: BambuddySession
    let file: BambuddyFile

    private var details: String {
        [
            file.slicedForModel,
            file.printTimeSeconds.map(BambuddyFormat.duration),
            file.filamentUsedGrams.map(BambuddyFormat.grams),
        ].compactMap(\.self).joined(separator: " \u{00B7} ")
    }

    var body: some View {
        HStack(spacing: 12) {
            BambuddyThumbnail(session: session, source: .file(file.id), isAvailable: file.thumbnailPath != nil)
                .frame(width: 52, height: 52)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: file.title)
                    .font(.headline)
                    .lineLimit(2)
                if !details.isEmpty {
                    Text(verbatim: details)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if file.title != file.filename {
                    Text(verbatim: file.filename)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
    }
}

struct FileDetailView: View {
    let session: BambuddySession
    let file: BambuddyFile

    @State private var showEnqueue = false

    var body: some View {
        List {
            Section {
                BambuddyThumbnail(session: session, source: .file(file.id), isAvailable: file.thumbnailPath != nil)
                    .frame(maxWidth: .infinity)
                    .frame(height: 220)
                    .listRowInsets(EdgeInsets())
                Text(verbatim: file.title)
                    .font(.headline)
            }

            Section {
                Button("Print", systemImage: "printer") { showEnqueue = true }
                    .disabled(!file.isPrintable)
            } footer: {
                if file.isPrintable {
                    Text("Adds the print to the queue.")
                } else {
                    Text("This file has not been sliced yet and can't be printed.")
                }
            }

            Section("Details") {
                row("File", file.filename)
                row("Folder", file.folderName)
                LabeledContent("Size") {
                    Text(Int64(file.fileSize), format: .byteCount(style: .file))
                }
                if let date = file.date {
                    LabeledContent("Date") {
                        Text(date, format: .dateTime.day().month().year().hour().minute())
                    }
                }
                row("Printer", file.slicedForModel)
                row("Duration", file.printTimeSeconds.map(BambuddyFormat.duration))
                row("Filament", file.filamentUsedGrams.map(BambuddyFormat.grams))
                row("Prints", String(file.printCount))
            }
        }
        .navigationTitle("Model")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showEnqueue) {
            EnqueueView(session: session, source: .file(file.id), title: file.title, slicedForModel: file.slicedForModel)
        }
    }

    @ViewBuilder
    private func row(_ title: LocalizedStringKey, _ value: String?) -> some View {
        if let value, !value.isEmpty {
            LabeledContent(title) { Text(verbatim: value) }
        }
    }
}

// MARK: - Print

/// Adds an archived print or a library file to the queue.
struct EnqueueView: View {
    @Environment(\.dismiss) private var dismiss
    let session: BambuddySession
    let source: BambuddyPrintSource
    let title: String
    let slicedForModel: String?
    var preferredPrinterID: Int?

    @State private var printerID: Int?
    @State private var plates: [BambuddyPlate] = []
    @State private var plate: Int?
    @State private var hasLoadedPlates = false
    @State private var startAutomatically = false
    @State private var isSending = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(verbatim: title)
                    if plates.count > 1 {
                        Picker("Plate", selection: $plate) {
                            ForEach(plates) { plate in
                                Text(verbatim: plateName(plate)).tag(Int?.some(plate.index))
                            }
                        }
                    }
                    Picker("Printer", selection: $printerID) {
                        Text("Choose").tag(Int?.none)
                        ForEach(session.printers) { printer in
                            Text(verbatim: printer.name).tag(Int?.some(printer.id))
                        }
                    }
                } footer: {
                    if let slicedForModel {
                        Text("Sliced for \(slicedForModel). Only choose a matching printer.")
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
            .navigationTitle("Print")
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
                            .disabled(printerID == nil || !hasLoadedPlates)
                    }
                }
            }
            .task { await load() }
            .interactiveDismissDisabled(isSending)
        }
    }

    private func plateName(_ plate: BambuddyPlate) -> String {
        if let name = plate.name, !name.isEmpty { return "\(plate.index): \(name)" }
        return String(plate.index)
    }

    private func load() async {
        await session.loadPrinters()
        if printerID == nil, session.printers.contains(where: { $0.id == preferredPrinterID }) {
            printerID = preferredPrinterID
        }
        guard case let .file(id) = source, let client = session.client else {
            hasLoadedPlates = true
            return
        }
        do {
            plates = try await client.plates(fileID: id)
            if plates.count > 1 { plate = plates.first?.index }
            hasLoadedPlates = true
        } catch is CancellationError {
            // The view disappeared
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func send() {
        guard let client = session.client, let printerID else { return }
        isSending = true
        Task {
            do {
                _ = try await client.enqueue(source, plate: plate, printerID: printerID, startAutomatically: startAutomatically)
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
            isSending = false
        }
    }
}
