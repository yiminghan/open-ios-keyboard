import KeyboardCore
import SwiftUI

struct ChinesePreferencesView: View {
    private struct Entry: Identifiable, Equatable {
        let key: String
        let preference: PinyinNineKeyPreference

        var id: String { key }

        var displayReading: String? {
            if let preferred = preference.preferredReading, !preferred.isEmpty {
                let topCandidateRev = preference.candidates.first?.revision ?? 0
                if preference.preferredReadingRevision >= topCandidateRev {
                    return Self.format(reading: preferred)
                }
            }
            if let candidateReading = preference.candidates.first?.reading, !candidateReading.isEmpty {
                return Self.format(reading: candidateReading)
            }
            if let preferred = preference.preferredReading, !preferred.isEmpty {
                return Self.format(reading: preferred)
            }
            return nil
        }

        var primaryTitle: String {
            if let firstCandidate = preference.candidates.first?.text {
                return firstCandidate
            }
            return displayReading ?? key
        }

        var secondaryCandidatePreview: String? {
            let others = preference.candidates.dropFirst().prefix(2).map(\.text)
            return others.isEmpty ? nil : others.joined(separator: " · ")
        }

        var searchableText: String {
            var parts = [key]
            if let displayReading { parts.append(displayReading) }
            if let preferred = preference.preferredReading {
                parts.append(preferred.joined())
            }
            for choice in preference.candidates {
                parts.append(choice.text)
                parts.append(choice.reading.joined())
            }
            return parts.joined(separator: " ").lowercased()
        }

        static func format(reading: [String]) -> String {
            reading.map(PinyinEngine.displayForm(ofSyllable:)).joined(separator: "'")
        }
    }

    @Environment(\.scenePhase) private var scenePhase
    @State private var entries: [Entry] = []
    @State private var searchText = ""
    @State private var selectedEntry: Entry?
    @State private var showingClearConfirmation = false
    @State private var notificationObserver: DarwinNotificationObserver?

    private let store: PinyinNineKeyPreferenceStore? = {
        guard let shared = KeyboardSettings.sharedDefaults() else { return nil }
        return PinyinNineKeyPreferenceStore(defaults: shared)
    }()

    private var filteredEntries: [Entry] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return entries }
        return entries.filter { $0.searchableText.contains(query) }
    }

    var body: some View {
        List {
            if store == nil {
                Section {
                    ContentUnavailableView(
                        "Learning Data Unavailable",
                        systemImage: "exclamationmark.triangle",
                        description: Text("Shared keyboard storage could not be opened right now.")
                    )
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
                }
            } else if entries.isEmpty {
                Section {
                    ContentUnavailableView(
                        "No Learned Words Yet",
                        systemImage: "character.book.closed",
                        description: Text("As you type with Chinese 9-Key Pinyin, OpenKeyboard remembers the words you pick most and lists them here.")
                    )
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
                }
            } else if filteredEntries.isEmpty {
                Section {
                    ContentUnavailableView.search(text: searchText)
                        .listRowBackground(Color.clear)
                }
            } else {
                Section("Learned Words (\(filteredEntries.count))") {
                    ForEach(filteredEntries) { entry in
                        Button {
                            selectedEntry = entry
                        } label: {
                            PreferenceRow(entry: entry)
                        }
                        .buttonStyle(.plain)
                    }
                    .onDelete(perform: deleteEntries)
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollDismissesKeyboard(.interactively)
        .searchable(text: $searchText, prompt: "Search words or pinyin")
        .refreshable { reload() }
        .navigationTitle("Chinese 9-Key Learning")
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            if !entries.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("Reset Learning", role: .destructive) {
                            showingClearConfirmation = true
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .accessibilityLabel("More actions")
                    }
                }
            }
        }
        .sheet(item: $selectedEntry) { entry in
            PreferenceDetailSheet(entry: entry) {
                selectedEntry = nil
                deleteEntry(key: entry.key)
            }
            .presentationDetents([.medium])
        }
        .confirmationDialog(
            "Reset Chinese 9-key learning?",
            isPresented: $showingClearConfirmation,
            titleVisibility: .visible
        ) {
            Button("Reset Learning", role: .destructive) {
                clearAll()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("OpenKeyboard will forget your preferred 9-key word choices and start fresh.")
        }
        .onAppear {
            reload()
            if notificationObserver == nil {
                notificationObserver = DarwinNotificationObserver(
                    name: PinyinNineKeyPreferenceStore.didChangeNotificationName
                ) {
                    reload()
                }
            }
        }
        .onDisappear {
            notificationObserver = nil
        }
        .onChange(of: scenePhase) {
            if scenePhase == .active {
                reload()
            }
        }
    }

    private func reload() {
        guard let store else {
            entries = []
            return
        }
        store.reload()
        entries = store.sortedEntries().map { Entry(key: $0.key, preference: $0.preference) }
    }

    private func deleteEntries(at offsets: IndexSet) {
        guard let store else { return }
        let keysToDelete = offsets.compactMap { filteredEntries.indices.contains($0) ? filteredEntries[$0].key : nil }
        for key in keysToDelete {
            store.removePreference(forKey: key)
        }
        reload()
        notifyKeyboardExtension()
    }

    private func deleteEntry(key: String) {
        store?.removePreference(forKey: key)
        reload()
        notifyKeyboardExtension()
    }

    private func clearAll() {
        store?.clear()
        reload()
        notifyKeyboardExtension()
    }

    private func notifyKeyboardExtension() {
        CFNotificationCenterPostNotification(
            CFNotificationCenterGetDarwinNotifyCenter(),
            CFNotificationName(KeyboardSettings.didChangeNotificationName as CFString),
            nil,
            nil,
            true
        )
    }

    private struct PreferenceRow: View {
        let entry: Entry

        var body: some View {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.primaryTitle)
                        .font(.body.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    if let reading = entry.displayReading, reading != entry.primaryTitle {
                        Text(reading)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 8)

                if let others = entry.secondaryCandidatePreview {
                    Text(others)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
    }

    private struct PreferenceDetailSheet: View {
        let entry: Entry
        let onForget: () -> Void

        @Environment(\.dismiss) private var dismiss

        var body: some View {
            NavigationStack {
                List {
                    Section("Key Sequence") {
                        LabeledContent("9-Key Digits", value: entry.key)
                        if let reading = entry.displayReading {
                            LabeledContent("Preferred Pinyin", value: reading)
                        }
                    }

                    if !entry.preference.candidates.isEmpty {
                        Section("Learned Order") {
                            ForEach(Array(entry.preference.candidates.enumerated()), id: \.offset) { index, choice in
                                HStack {
                                    Text(choice.text)
                                        .font(.body.weight(index == 0 ? .semibold : .regular))
                                    if !choice.reading.isEmpty {
                                        Text(Entry.format(reading: choice.reading))
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if choice.count > 1 {
                                        Text("Picked \(choice.count)×")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }

                    Section {
                        Button("Forget This Combination", role: .destructive) {
                            onForget()
                        }
                    }
                }
                .navigationTitle(entry.primaryTitle)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
            }
        }
    }
}

final class DarwinNotificationObserver: @unchecked Sendable {
    private let name: String
    private let onNotify: @MainActor @Sendable () -> Void

    init(name: String, onNotify: @escaping @MainActor @Sendable () -> Void) {
        self.name = name
        self.onNotify = onNotify
        CFNotificationCenterAddObserver(
            CFNotificationCenterGetDarwinNotifyCenter(),
            Unmanaged.passUnretained(self).toOpaque(),
            Self.callback,
            name as CFString,
            nil,
            .deliverImmediately
        )
    }

    deinit {
        CFNotificationCenterRemoveObserver(
            CFNotificationCenterGetDarwinNotifyCenter(),
            Unmanaged.passUnretained(self).toOpaque(),
            CFNotificationName(name as CFString),
            nil
        )
    }

    private static let callback: CFNotificationCallback = { _, observer, _, _, _ in
        guard let observer else { return }
        let target = Unmanaged<DarwinNotificationObserver>.fromOpaque(observer).takeUnretainedValue()
        Task { @MainActor [weak target] in
            target?.onNotify()
        }
    }
}

#Preview {
    NavigationStack {
        ChinesePreferencesView()
    }
}
