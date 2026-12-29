import KeyboardCore
import SwiftUI

struct LinkT3ProjectView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var address = ""
    @State private var couldNotSave = false

    private var url: URL? { T3Webhook.validatedURL(address) }
    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Project name", text: $name)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("Webhook address", text: $address)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } footer: {
                    if !address.isEmpty, url == nil {
                        Text("That isn’t a T3 webhook address.").foregroundStyle(.red)
                    } else if couldNotSave {
                        Text("Couldn’t save the link. Try again.").foregroundStyle(.red)
                    } else {
                        Text("In T3 Code, add a webhook task to the project, put {{body.idea}} in its prompt, and copy its address. Anyone with the address can start threads on your Mac, so it’s stored in the Keychain.")
                    }
                }
                Section {
                    Text("Or run Tools/link-t3-project on your Mac and scan the code with the Camera app.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Link a Project")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Link") {
                        guard let url else { return }
                        if QuickActionCoordinator.shared.linkProject(named: trimmedName, url: url) {
                            dismiss()
                        } else {
                            couldNotSave = true
                        }
                    }
                    .disabled(trimmedName.isEmpty || url == nil)
                }
            }
        }
    }
}
