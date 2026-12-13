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

        var isReadingOnlyLead: Bool {
            guard preference.preferredReading != nil else { return false }
            let topCandidateRev = preference.candidates.first?.revision ?? 0
            return preference.preferredReadingRevision > topCandidateRev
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

        private static func format(reading: [String]) -> String {
            reading.map(PinyinEngine.displayForm(ofSyllable:)).joined(separator: "'")
        }
    }

    @Environment(\.scenePhase) private var scenePhase
    @State private var entries: [Entry] = []
    @State private var searchText = ""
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
        VStack(spacing: 0) {
            if !entries.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    TextField("Search digits, pinyin, or text", text: $searchText)
                        .font(.subheadline)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.search)
                    if !searchText.isEmpty {
                        Button {
                            searchText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.subheadline)
                                .foregroundStyle(.tertiary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Clear search")
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .padding(.horizontal, 20)
                .padding(.top, 4)
                .padding(.bottom, 6)
            }

            List {
                if entries.isEmpty {
                    Section {
                        ContentUnavailableView(
                            "No Saved Preferences",
                            systemImage: "character.book.closed"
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
                    Section("Learned Combinations (\(filteredEntries.count))") {
                        ForEach(filteredEntries) { entry in
                            PreferenceRow(entry: entry)
                        }
                        .onDelete(perform: deleteEntries)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .contentMargins(.top, entries.isEmpty ? nil : 4, for: .scrollContent)
            .scrollDismissesKeyboard(.interactively)
            .refreshable { reload() }
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("9-Key Preferences")
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            if !entries.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Clear All", role: .destructive) {
                        showingClearConfirmation = true
                    }
                }
            }
        }
        .confirmationDialog(
            "Reset all Chinese 9-key preferences?",
            isPresented: $showingClearConfirmation,
            titleVisibility: .visible
        ) {
            Button("Clear All Preferences", role: .destructive) {
                clearAll()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The Chinese 9-key keyboard will return to default dictionary rankings for all combinations.")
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

        private static let padLetters: [Character: String] = [
            "2": "abc", "3": "def", "4": "ghi", "5": "jkl",
            "6": "mno", "7": "pqrs", "8": "tuv", "9": "wxyz",
        ]

        private var singleKeyLetters: String? {
            guard entry.key.count == 1, let digit = entry.key.first else { return nil }
            return Self.padLetters[digit]
        }

        var body: some View {
            HStack(alignment: .center, spacing: 8) {
                HStack(spacing: 4) {
                    Text(entry.key)
                        .font(.system(.subheadline, design: .monospaced).weight(.semibold))
                    if let singleKeyLetters {
                        Text(singleKeyLetters)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .fixedSize()

                if let reading = entry.displayReading {
                    Text(reading)
                        .font(.subheadline)
                        .foregroundStyle(entry.isReadingOnlyLead ? Color.accentColor : .secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                if !entry.preference.candidates.isEmpty {
                    let visible = Array(entry.preference.candidates.prefix(3))
                    let extraCount = entry.preference.candidates.count - visible.count
                    HStack(spacing: 6) {
                        ForEach(Array(visible.enumerated()), id: \.offset) { index, choice in
                            let isLead = index == 0 && !entry.isReadingOnlyLead
                            HStack(spacing: 3) {
                                Text(choice.text)
                                    .font(.subheadline.weight(isLead ? .semibold : .regular))
                                if choice.count > 1 {
                                    Text("×\(choice.count)")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(isLead ? Color.accentColor.opacity(0.85) : .secondary)
                                }
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(
                                isLead ? Color.accentColor.opacity(0.14) : Color(.secondarySystemFill),
                                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                            )
                            .foregroundStyle(isLead ? Color.accentColor : .primary)
                            .lineLimit(1)
                        }
                        if extraCount > 0 {
                            Text("+\(extraCount)")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                    .fixedSize()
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
