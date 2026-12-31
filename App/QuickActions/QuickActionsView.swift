import KeyboardCore
import SwiftUI

struct QuickActionsView: View {
    private var coordinator: QuickActionCoordinator { .shared }

    @State private var settings = QuickActionCoordinator.shared.loadSettings()
    @State private var editing: QuickAction?

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $settings.isEnabled) {
                    Label("Quick Actions", systemImage: "bolt.fill")
                }
            } footer: {
                Text("Tap the bolt on the keyboard, then say or type what you want. You always check it before it runs.")
            }

            if settings.isEnabled {
                Section {
                    ForEach(QuickActionKind.builtIn) { kind in
                        Toggle(isOn: isEnabled(kind)) {
                            Label(kind.defaultName, systemImage: kind.symbolName)
                        }
                    }
                }
                shortcutsSection
            }
        }
        .navigationTitle("Quick Actions")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editing) { shortcut in
            ShortcutEditorView(
                shortcut: shortcut,
                isNew: !settings.shortcuts.contains { $0.id == shortcut.id },
                onSave: save
            )
        }
        .onAppear(perform: reload)
        .onChange(of: settings) { coordinator.save(settings) }
    }

    private var shortcutsSection: some View {
        Section {
            ForEach(settings.shortcuts) { shortcut in
                Button {
                    editing = shortcut
                } label: {
                    Label {
                        Text(shortcut.name).foregroundStyle(.primary)
                    } icon: {
                        Image(systemName: shortcut.kind.symbolName)
                    }
                }
                .tint(.primary)
            }
            .onDelete { settings.shortcuts.remove(atOffsets: $0) }

            Button {
                editing = QuickAction(kind: .shortcut, name: "")
            } label: {
                Label("Add from Shortcuts", systemImage: "plus")
            }
        } header: {
            Text("Your Shortcuts")
        } footer: {
            Text("Make a shortcut in Apple’s Shortcuts app first. Then add it here to run it from the keyboard.")
        }
    }

    private func isEnabled(_ kind: QuickActionKind) -> Binding<Bool> {
        Binding(get: { settings.isEnabled(kind) }, set: { settings.setEnabled($0, for: kind) })
    }

    private func reload() {
        settings = coordinator.loadSettings()
    }

    private func save(_ shortcut: QuickAction) {
        settings.upsert(shortcut)
    }
}
