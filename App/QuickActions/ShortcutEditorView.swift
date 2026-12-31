import KeyboardCore
import SwiftUI

/// Puts a shortcut the user already made on the keyboard. iOS has no way to list them, so its name is typed in.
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
                if isNew { makeSection }
                nameSection
                Section {
                    TextField("When to use it (optional)", text: $shortcut.whenToUse, axis: .vertical)
                        .lineLimit(1...4)
                } footer: {
                    Text("Asking for it by name always works. Add this to ask in other words, such as “when I say how much water I drank”.")
                }
            }
            .navigationTitle(isNew ? "Add from Shortcuts" : "Edit Shortcut")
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

    private var makeSection: some View {
        Section {
            Button {
                openURL(ShortcutLink.app)
            } label: {
                Label("Open Shortcuts", systemImage: "arrow.up.forward.app")
            }
            NavigationLink {
                T3ShortcutGuideView()
            } label: {
                Label("Make One for T3 Code", systemImage: "chevron.left.forwardslash.chevron.right")
            }
        } header: {
            Text("1. Make it in Shortcuts")
        } footer: {
            Text("Already have it? Go to step 2.")
        }
    }

    private var nameSection: some View {
        Section {
            TextField("Shortcut name", text: $shortcut.name)
                .autocorrectionDisabled()
            Button("Try It") {
                if let url = ShortcutLink.run(name: cleaned.name) { openURL(url) }
            }
            .disabled(cleaned.name.isEmpty)
        } header: {
            if isNew { Text("2. Add it to the keyboard") }
        } footer: {
            Text("Type its name exactly as it appears in Shortcuts.")
        }
    }
}

/// How to make a shortcut that sends an idea to a T3 Code webhook task.
private struct T3ShortcutGuideView: View {
    @Environment(\.openURL) private var openURL

    var body: some View {
        List {
            Section("In T3 Code") {
                Text("Add a scheduled task with a webhook trigger to your project.")
                Text("Put \(Text(verbatim: "{{body.idea}}").monospaced()) in its prompt, then copy the webhook address.")
            }
            Section {
                Text("Make a shortcut with the action **Get Contents of URL** and paste the address.")
                Text("Tap the arrow on the action. Set Method to **POST** and Request Body to **JSON**.")
                Text("Add a text field named \(Text(verbatim: "idea").monospaced()) and set it to **Shortcut Input**, under Select Variable.")
                Text("Give the shortcut a short name, such as **New Idea**.")
                Button("Open Shortcuts") { openURL(ShortcutLink.app) }
            } header: {
                Text("In Shortcuts")
            } footer: {
                Text("Then go back and add it to the keyboard. Say “run New Idea”, then your idea. iOS asks for permission the first time. Keep the address private: anyone who has it can start threads on your computer.")
            }
        }
        .navigationTitle("T3 Code Shortcut")
        .navigationBarTitleDisplayMode(.inline)
    }
}
