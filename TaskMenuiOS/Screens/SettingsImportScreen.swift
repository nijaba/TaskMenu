import SwiftUI

/// Import Settings: paste or type settings text (or JSON), see what will
/// change and what is skipped, then apply.
struct SettingsImportScreen: View {
    let state: AppState
    /// Called with "Applied 3 settings." after Apply.
    let onApplied: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    PasteButton(payloadType: String.self) { strings in
                        let pasted = strings.joined(separator: "\n")
                        Task { @MainActor in text = pasted }
                    }
                    TextEditor(text: $text)
                        .font(.footnote.monospaced())
                        .frame(height: 220) // Leaves the preview in sight.
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .accessibilityLabel("Settings text")
                } footer: {
                    Text("Paste settings exported from TaskMenu. Only the settings in the text are changed.")
                }
                if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Section("Preview") {
                        switch preview {
                        case .success(let preview): Text(preview.text)
                        case .failure(let error): Text(error.message).foregroundStyle(.red)
                        }
                    }
                    .font(.footnote)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Import Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Apply", action: apply).disabled(!hasChanges)
                }
            }
        }
    }

    private var preview: Result<SettingsImportPreview, SettingsTransferError> {
        Result { try state.previewSettingsImport(text) }
            .mapError { $0 as? SettingsTransferError ?? .invalidJSON }
    }

    private var hasChanges: Bool {
        (try? preview.get())?.changes.isEmpty == false
    }

    private func apply() {
        guard let preview = try? preview.get() else { return }
        let count = state.applySettingsImport(preview)
        onApplied("Applied \(count) \(count == 1 ? "setting" : "settings").")
        dismiss()
    }
}
