import Networking
import PandaModels
import SwiftUI

/// Creates a spool or edits an existing one.
struct SpoolEditView: View {
    @Environment(\.dismiss) private var dismiss
    let viewModel: FilamentViewModel
    let original: BambuddySpool?

    @State private var draft: BambuddySpoolDraft
    @State private var isSaving = false
    @State private var errorMessage: String?

    private static let commonMaterials = ["PLA", "PETG", "ABS", "ASA", "TPU", "PC", "PA", "PVA"]

    init(viewModel: FilamentViewModel, original: BambuddySpool?) {
        self.viewModel = viewModel
        self.original = original
        _draft = State(initialValue: original.map(BambuddySpoolDraft.init) ?? BambuddySpoolDraft())
    }

    var body: some View {
        NavigationStack {
            Form {
                if let errorMessage {
                    Text(verbatim: errorMessage)
                        .foregroundStyle(.red)
                }

                Section("Filament") {
                    HStack {
                        TextField("Material", text: $draft.material)
                            .textInputAutocapitalization(.characters)
                            .autocorrectionDisabled()
                        Menu("Choose Material", systemImage: "chevron.up.chevron.down") {
                            ForEach(materials, id: \.self) { material in
                                Button { draft.material = material } label: { Text(verbatim: material) }
                            }
                        }
                        .labelStyle(.iconOnly)
                    }
                    TextField("Type, e.g. Matte", text: $draft.subtype)
                    TextField("Brand", text: $draft.brand)
                    TextField("Color Name", text: $draft.colorName)
                    ColorPicker("Color", selection: color, supportsOpacity: false)
                }

                Section("Weight") {
                    number("Full Spool", value: $draft.labelWeight)
                    LabeledContent("Remaining") {
                        TextField("Remaining", value: $draft.remainingWeight, format: .number.precision(.fractionLength(0...1)))
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                        Text(verbatim: "g")
                    }
                    number("Empty Spool Weight", value: $draft.coreWeight)
                }

                Section("Details") {
                    Picker("Storage Location", selection: $draft.locationId) {
                        Text("None").tag(Int?.none)
                        ForEach(viewModel.locations) { location in
                            Text(verbatim: location.name).tag(Int?.some(location.id))
                        }
                    }
                    LabeledContent("Cost per kg") {
                        TextField("Cost per kg", value: $draft.costPerKg, format: .number.precision(.fractionLength(0...2)))
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                    }
                    TextField("Note", text: $draft.note, axis: .vertical)
                }
            }
            .navigationTitle(original == nil ? "Add Spool" : "Edit Spool")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isSaving {
                        ProgressView()
                    } else {
                        Button("Save") { save() }
                            .disabled(!draft.isValid)
                    }
                }
            }
            .onChange(of: draft.labelWeight) { old, new in
                // A new spool is full unless something else was entered
                if original == nil, draft.remainingWeight == Double(old) {
                    draft.remainingWeight = Double(new)
                }
            }
            .interactiveDismissDisabled(isSaving)
        }
    }

    private var materials: [String] {
        Set(viewModel.materials + Self.commonMaterials).sorted()
    }

    private var color: Binding<Color> {
        Binding {
            draft.rgba.flatMap { AMSTray.parseColor(from: $0) } ?? .gray
        } set: { color in
            let resolved = color.resolve(in: EnvironmentValues())
            func byte(_ value: Float) -> Int {
                Int((min(max(value, 0), 1) * 255).rounded())
            }
            draft.rgba = String(format: "%02X%02X%02XFF", byte(resolved.red), byte(resolved.green), byte(resolved.blue))
        }
    }

    private func number(_ title: LocalizedStringKey, value: Binding<Int>) -> some View {
        LabeledContent(title) {
            TextField(title, value: value, format: .number.grouping(.never))
                .keyboardType(.numberPad)
                .multilineTextAlignment(.trailing)
            Text(verbatim: "g")
        }
    }

    private func save() {
        isSaving = true
        Task {
            do {
                try await viewModel.save(draft, original: original)
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
            isSaving = false
        }
    }
}
