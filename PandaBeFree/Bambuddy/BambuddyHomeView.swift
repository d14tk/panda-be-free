import Networking
import PandaModels
import SwiftUI

enum BambuddyRoute: Hashable {
    case filament
    case spool(Int)
    case library
    case folder(BambuddyFolder)
    case file(BambuddyFile)
    case queue
    case archives
    case archive(BambuddyArchive)
    case projects
    case project(id: Int, name: String)
    case virtualPrinters
    case virtualPrinter(BambuddyVirtualPrinter)
    case maintenance
    case statistics
}

/// Entry to everything the app offers with a Bambuddy server.
struct BambuddyHomeView: View {
    @State private var session: BambuddySession
    @State private var filament: FilamentViewModel
    @State private var path: [BambuddyRoute] = []
    @State private var showSetup = false
    @State private var showScanner = false
    @State private var showDisconnectConfirmation = false

    init() {
        let session = BambuddySession()
        _session = State(initialValue: session)
        _filament = State(initialValue: FilamentViewModel(session: session))
    }

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if session.server == nil {
                    notConnected
                } else {
                    menu
                }
            }
            .navigationTitle(Text(verbatim: "Bambuddy"))
            .navigationDestination(for: BambuddyRoute.self, destination: destination)
        }
        .task(id: session.server) {
            await session.loadPrinters()
        }
        .sheet(isPresented: $showSetup) {
            BambuddySetupView(session: session)
        }
        .fullScreenCover(isPresented: $showScanner) {
            QRScannerView(prompt: "Scan the QR code on a spool label.") { code in
                guard case let .spool(id) = BambuddyQRCode(code) else { return false }
                path = [.filament, .spool(id)]
                return true
            }
        }
        .confirmationDialog("Disconnect from Bambuddy?", isPresented: $showDisconnectConfirmation, titleVisibility: .visible) {
            Button("Disconnect", role: .destructive) {
                session.disconnect()
                filament.reset()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Address and API key are removed from this iPhone. The inventory on the server stays unchanged.")
        }
    }

    @ViewBuilder
    private func destination(_ route: BambuddyRoute) -> some View {
        switch route {
        case .filament: FilamentView(viewModel: filament)
        case let .spool(id): SpoolDetailView(viewModel: filament, spoolID: id)
        case .library: LibraryView(session: session)
        case let .folder(folder): LibraryView(session: session, folder: folder)
        case let .file(file): FileDetailView(session: session, file: file)
        case .queue: QueueView(session: session)
        case .archives: ArchiveListView(session: session)
        case let .archive(archive): ArchiveDetailView(session: session, archive: archive)
        case .projects: ProjectListView(session: session)
        case let .project(id, name): ProjectDetailView(session: session, projectID: id, name: name)
        case .virtualPrinters: VirtualPrinterListView(session: session)
        case let .virtualPrinter(printer): VirtualPrinterDetailView(session: session, printer: printer)
        case .maintenance: MaintenanceView(session: session)
        case .statistics: StatisticsView(session: session)
        }
    }

    private var notConnected: some View {
        ContentUnavailableView {
            Label("Bambuddy Server", systemImage: "server.rack")
        } description: {
            Text("Connect your Bambuddy server to manage filament, models, prints, projects, virtual printers and maintenance.")
        } actions: {
            Button("Connect") { showSetup = true }
                .buttonStyle(.borderedProminent)
        }
    }

    private var menu: some View {
        List {
            Section {
                NavigationLink(value: BambuddyRoute.filament) {
                    Label("Filament", systemImage: "circle.circle.fill")
                }
                NavigationLink(value: BambuddyRoute.library) {
                    Label("Models", systemImage: "cube.fill")
                }
                NavigationLink(value: BambuddyRoute.queue) {
                    Label("Print Queue", systemImage: "list.number")
                }
                NavigationLink(value: BambuddyRoute.archives) {
                    Label("Archive", systemImage: "archivebox.fill")
                }
                NavigationLink(value: BambuddyRoute.projects) {
                    Label("Projects", systemImage: "folder.fill")
                }
            }

            Section {
                NavigationLink(value: BambuddyRoute.virtualPrinters) {
                    Label("Virtual Printers", systemImage: "printer.dotmatrix.fill")
                }
                NavigationLink(value: BambuddyRoute.maintenance) {
                    Label("Maintenance", systemImage: "wrench.and.screwdriver.fill")
                }
                NavigationLink(value: BambuddyRoute.statistics) {
                    Label("Statistics", systemImage: "chart.bar.fill")
                }
            }

            Section {
                Button("Scan Spool Label", systemImage: "qrcode.viewfinder") { showScanner = true }
            }

            Section {
                Button("Disconnect from Bambuddy", systemImage: "xmark.circle", role: .destructive) {
                    showDisconnectConfirmation = true
                }
            } footer: {
                if let server = session.server {
                    Text(verbatim: server.url.absoluteString)
                }
            }
        }
    }
}

// MARK: - Shared Views

/// Preview image of an archived print or a library file.
struct BambuddyThumbnail: View {
    let session: BambuddySession
    let source: BambuddyPrintSource
    let isAvailable: Bool

    @State private var image: UIImage?

    private static let cache = NSCache<NSString, UIImage>()

    var body: some View {
        RoundedRectangle(cornerRadius: 8)
            .fill(Color(.systemGray5))
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                } else {
                    Image(systemName: "cube")
                        .foregroundStyle(.secondary)
                }
            }
            .clipShape(.rect(cornerRadius: 8))
            .task(id: source) { await load() }
    }

    private func load() async {
        guard isAvailable, let client = session.client else { return }
        let key = "\(source)" as NSString
        if let cached = Self.cache.object(forKey: key) {
            image = cached
            return
        }
        let data: Data? = switch source {
        case let .archive(id): try? await client.thumbnail(archiveID: id)
        case let .file(id): try? await client.thumbnail(fileID: id)
        }
        guard let data, let loaded = UIImage(data: data) else { return }
        Self.cache.setObject(loaded, forKey: key)
        image = loaded
    }
}

struct OutcomeIcon: View {
    let outcome: BambuddyPrintOutcome

    var body: some View {
        switch outcome {
        case .waiting: icon("clock", .secondary, "Waiting")
        case .printing: icon("printer.fill", .blue, "Printing")
        case .completed: icon("checkmark.circle.fill", .green, "Completed")
        case .failed: icon("xmark.octagon.fill", .red, "Failed")
        case .cancelled: icon("slash.circle", .orange, "Cancelled")
        case .unknown: icon("questionmark.circle", .secondary, "Unknown")
        }
    }

    private func icon(_ name: String, _ color: Color, _ label: LocalizedStringKey) -> some View {
        Image(systemName: name)
            .foregroundStyle(color)
            .accessibilityLabel(label)
    }
}

enum BambuddyFormat {
    static func duration(_ seconds: Int) -> String {
        Duration.seconds(seconds).formatted(.units(allowed: [.days, .hours, .minutes], width: .narrow))
    }

    static func grams(_ value: Double) -> String {
        "\(value.formatted(.number.precision(.fractionLength(0...1)))) g"
    }
}

/// Loading state of a list: progress, error with retry, or empty.
struct LoadingOverlay: View {
    let isEmpty: Bool
    let hasLoaded: Bool
    let errorMessage: String?
    let emptyTitle: LocalizedStringKey
    let emptyImage: String

    var body: some View {
        if isEmpty {
            if let errorMessage {
                ContentUnavailableView {
                    Label("Loading Failed", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(verbatim: errorMessage)
                }
            } else if hasLoaded {
                ContentUnavailableView(emptyTitle, systemImage: emptyImage)
            } else {
                ProgressView()
            }
        }
    }
}

extension View {
    /// Alert for a failed action.
    func errorAlert(_ message: Binding<String?>) -> some View {
        alert(
            "Action Failed",
            isPresented: Binding(get: { message.wrappedValue != nil }, set: { if !$0 { message.wrappedValue = nil } })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(verbatim: message.wrappedValue ?? "")
        }
    }
}
