import KeyboardCore
import SwiftUI

/// Adds or changes a shortcut. iOS has no way to list the user’s shortcuts, so its name is typed in.
struct ShortcutEditorView: View {
    @State var shortcut: QuickAction
    let isNew: Bool
    let onSave: (QuickAction) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    private var cleaned: QuickAction {
        var result = shortcut
        result.name = shortcut.name.trimmingCharacters(in: .whitespacesAndNewlines)
        result.whenToUse = shortcut.whenToUse.trimmingCharacters(in: .whitespacesAndNewlines)
        return result
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Shortcut name", text: $shortcut.name)
                        .autocorrectionDisabled()
                } footer: {
                    Text("Exactly as it appears in the Shortcuts app.")
                }
                Section {
                    TextField("When to use it (optional)", text: $shortcut.whenToUse, axis: .vertical)
                        .lineLimit(1...4)
                } footer: {
                    Text("Asking for it by name always works. Add this to ask in other words, such as “when I say how much water I drank”.")
                }
                Section {
                    Button("Try It") {
                        if let url = ShortcutLink.run(name: cleaned.name) { openURL(url) }
                    }
                    .disabled(cleaned.name.isEmpty)
                }
            }
            .navigationTitle(isNew ? "Add Shortcut" : "Edit Shortcut")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isNew ? "Add" : "Save") {
                        onSave(cleaned)
                        dismiss()
                    }
                    .disabled(cleaned.name.isEmpty)
                }
            }
        }
    }
}
