import Networking
import PandaModels
import SwiftUI

/// Connects the app to a Bambuddy server with an API key.
struct BambuddySetupView: View {
    @Environment(\.dismiss) private var dismiss
    let viewModel: FilamentViewModel

    @State private var address = ""
    @State private var apiKey = ""
    @State private var showScanner = false
    @State private var isConnecting = false
    @State private var errorMessage: String?

    private var server: BambuddyServer? {
        BambuddyServer(address: address, apiKey: apiKey)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Button {
                        showScanner = true
                    } label: {
                        Label("Scan QR Code", systemImage: "qrcode.viewfinder")
                    }
                } footer: {
                    Text("In Bambuddy, open Settings, API Keys and create a key. The QR code shown afterwards contains address and key.")
                }

                Section {
                    TextField("Server Address", text: $address, prompt: Text(verbatim: "https://bambuddy.example.com"))
                        .keyboardType(.URL)
                        .textContentType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("API Key", text: $apiKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } footer: {
                    if let errorMessage {
                        Text(errorMessage)
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("Bambuddy Server")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isConnecting {
                        ProgressView()
                    } else {
                        Button("Connect") { connect() }
                            .disabled(server == nil)
                    }
                }
            }
            .fullScreenCover(isPresented: $showScanner) {
                QRScannerView(prompt: "Scan the QR code of the API key.") { code in
                    guard case let .server(scanned) = BambuddyQRCode(code) else { return false }
                    address = scanned.url.absoluteString
                    apiKey = scanned.apiKey
                    connect()
                    return true
                }
            }
            .interactiveDismissDisabled(isConnecting)
        }
    }

    private func connect() {
        guard let server, !isConnecting else { return }
        isConnecting = true
        errorMessage = nil
        Task {
            do {
                try await viewModel.connect(to: server)
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
            isConnecting = false
        }
    }
}
