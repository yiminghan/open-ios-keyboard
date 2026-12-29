import KeyboardCore
import SwiftUI

struct QuickActionsView: View {
    private var coordinator: QuickActionCoordinator { .shared }

    @State private var settings = QuickActionCoordinator.shared.loadSettings()
    @State private var editing: QuickAction?
    @State private var isLinkingProject = false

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
                if settings.isEnabled(.t3Thread) { projectsSection }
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
        .sheet(isPresented: $isLinkingProject, onDismiss: reload) { LinkT3ProjectView() }
        .onAppear(perform: reload)
        .onChange(of: coordinator.pendingLink == nil) { reload() }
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
                Label("Add Shortcut", systemImage: "plus")
            }
        } header: {
            Text("Your Shortcuts")
        } footer: {
            Text("Run anything from the Shortcuts app by asking for it.")
        }
    }

    private var projectsSection: some View {
        Section {
            ForEach(settings.projects) { Text($0.name) }
                .onDelete { offsets in
                    let ids = offsets.map { settings.projects[$0].id }
                    ids.forEach(coordinator.removeProject)
                    reload()
                }
            Button {
                isLinkingProject = true
            } label: {
                Label("Link a Project", systemImage: "plus")
            }
        } header: {
            Text("T3 Projects")
        } footer: {
            if settings.projects.isEmpty {
                Text("Start T3 Thread shows on the keyboard once a project is linked.")
            }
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
