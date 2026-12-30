import Networking
import SwiftUI

struct ProjectListView: View {
    let session: BambuddySession

    @State private var projects: [BambuddyProject] = []
    @State private var hasLoaded = false
    @State private var errorMessage: String?
    @State private var showNewProject = false

    var body: some View {
        List {
            section("Active", projects.filter(\.isActive))
            section("Finished", projects.filter { !$0.isActive })
        }
        .overlay {
            LoadingOverlay(
                isEmpty: projects.isEmpty,
                hasLoaded: hasLoaded,
                errorMessage: errorMessage,
                emptyTitle: "No Projects",
                emptyImage: "folder"
            )
        }
        .navigationTitle("Projects")
        .toolbar {
            Button("New Project", systemImage: "plus") { showNewProject = true }
        }
        .refreshable { await load() }
        .task { await load() }
        .sheet(isPresented: $showNewProject, onDismiss: { Task { await load() } }) {
            NewProjectView(session: session)
        }
    }

    @ViewBuilder
    private func section(_ title: LocalizedStringKey, _ projects: [BambuddyProject]) -> some View {
        if !projects.isEmpty {
            Section(title) {
                ForEach(projects) { project in
                    NavigationLink(value: BambuddyRoute.project(id: project.id, name: project.name)) {
                        ProjectRow(project: project)
                    }
                }
            }
        }
    }

    private func load() async {
        guard let client = session.client else { return }
        do {
            projects = try await client.projects()
            errorMessage = nil
            hasLoaded = true
        } catch is CancellationError {
            // The view disappeared
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private struct ProjectRow: View {
    let project: BambuddyProject

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: project.name)
                .font(.headline)
            if let description = project.description, !description.isEmpty {
                Text(verbatim: description)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            if let progress = project.progressPercent {
                ProgressView(value: min(max(progress, 0), 100), total: 100)
            }
            HStack(spacing: 12) {
                count("checkmark.circle", project.completedCount, "Completed")
                count("xmark.octagon", project.failedCount, "Failed")
                count("clock", project.queueCount, "Waiting")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }

    private func count(_ image: String, _ value: Int?, _ label: LocalizedStringKey) -> some View {
        Label {
            Text(verbatim: "\(value ?? 0)")
        } icon: {
            Image(systemName: image)
                .accessibilityLabel(label)
        }
    }
}

// MARK: - Detail

struct ProjectDetailView: View {
    let session: BambuddySession
    let projectID: Int
    let name: String

    @State private var project: BambuddyProjectDetail?
    @State private var parts: [BambuddyPart] = []
    @State private var archives: [BambuddyArchive] = []
    @State private var loadError: String?
    @State private var actionError: String?
    @State private var isWorking = false

    var body: some View {
        List {
            if let project {
                overview(project)
            }
            if !parts.isEmpty {
                Section("Parts List") {
                    ForEach(parts) { part in
                        partRow(part)
                    }
                }
            }
            if !archives.isEmpty {
                Section("Prints") {
                    ForEach(archives) { archive in
                        NavigationLink(value: BambuddyRoute.archive(archive)) {
                            ArchiveRow(session: session, archive: archive)
                        }
                    }
                }
            }
        }
        .overlay {
            LoadingOverlay(
                isEmpty: project == nil,
                hasLoaded: false,
                errorMessage: loadError,
                emptyTitle: "No Projects",
                emptyImage: "folder"
            )
        }
        .disabled(isWorking)
        .navigationTitle(Text(verbatim: project?.name ?? name))
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task { await load() }
        .errorAlert($actionError)
    }

    @ViewBuilder
    private func overview(_ project: BambuddyProjectDetail) -> some View {
        Section {
            if let description = project.description, !description.isEmpty {
                Text(verbatim: description)
            }
            Picker("Status", selection: status(project)) {
                Text("Active").tag("active")
                Text("Completed").tag("completed")
                Text("Archived").tag("archived")
                if !["active", "completed", "archived"].contains(project.status) {
                    Text(verbatim: project.status).tag(project.status)
                }
            }
            if let progress = project.stats?.progressPercent {
                ProgressView(value: min(max(progress, 0), 100), total: 100) {
                    Text("Progress")
                } currentValueLabel: {
                    Text(verbatim: "\(Int(progress.rounded())) %")
                }
            }
        }

        if let stats = project.stats {
            Section("Statistics") {
                LabeledContent("Completed") { Text(verbatim: "\(stats.completedPrints ?? 0)") }
                LabeledContent("Failed") { Text(verbatim: "\(stats.failedPrints ?? 0)") }
                LabeledContent("Waiting") { Text(verbatim: "\(stats.queuedPrints ?? 0)") }
                if let hours = stats.totalPrintTimeHours {
                    LabeledContent("Print Time") { Text(verbatim: BambuddyFormat.duration(Int(hours * 3600))) }
                }
                if let grams = stats.totalFilamentGrams {
                    LabeledContent("Filament") { Text(verbatim: BambuddyFormat.grams(grams)) }
                }
            }
        }

        if let notes = project.notes, !notes.isEmpty {
            Section("Note") {
                Text(verbatim: notes)
            }
        }
    }

    private func partRow(_ part: BambuddyPart) -> some View {
        Stepper(value: acquired(part), in: 0...max(part.quantityNeeded, part.quantityAcquired)) {
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    if part.isComplete {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    }
                    Text(verbatim: part.name)
                }
                Text(verbatim: "\(part.quantityAcquired) / \(part.quantityNeeded)")
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Actions

    private func acquired(_ part: BambuddyPart) -> Binding<Int> {
        Binding {
            part.quantityAcquired
        } set: { quantity in
            perform { client in
                let updated = try await client.setAcquired(quantity, part: part, projectID: projectID)
                if let index = parts.firstIndex(where: { $0.id == updated.id }) { parts[index] = updated }
            }
        }
    }

    private func status(_ project: BambuddyProjectDetail) -> Binding<String> {
        Binding {
            project.status
        } set: { status in
            perform { client in
                _ = try await client.setStatus(status, projectID: projectID)
                await load()
            }
        }
    }

    private func load() async {
        guard let client = session.client else { return }
        do {
            async let project = client.project(id: projectID)
            async let parts = client.parts(projectID: projectID)
            async let archives = client.archives(projectID: projectID)
            self.project = try await project
            self.parts = try await parts
            self.archives = try await archives
            loadError = nil
        } catch is CancellationError {
            // The view disappeared
        } catch {
            loadError = error.localizedDescription
            if project != nil { actionError = error.localizedDescription }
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
        }
    }
}

// MARK: - New Project

private struct NewProjectView: View {
    @Environment(\.dismiss) private var dismiss
    let session: BambuddySession

    @State private var name = ""
    @State private var description = ""
    @State private var isSaving = false
    @State private var errorMessage: String?

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespaces)
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name", text: $name)
                TextField("Description", text: $description, axis: .vertical)
                if let errorMessage {
                    Text(verbatim: errorMessage)
                        .foregroundStyle(.red)
                }
            }
            .navigationTitle("New Project")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(trimmedName.isEmpty || isSaving)
                }
            }
        }
    }

    private func save() {
        guard let client = session.client else { return }
        isSaving = true
        Task {
            do {
                _ = try await client.createProject(
                    name: trimmedName,
                    description: description.trimmingCharacters(in: .whitespacesAndNewlines)
                )
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
            isSaving = false
        }
    }
}
