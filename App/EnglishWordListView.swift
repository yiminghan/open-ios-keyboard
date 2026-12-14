import KeyboardCore
import SwiftUI

struct EnglishWordListView: View {
    private struct WordDraft: Identifiable {
        let id = UUID()
        let originalWord: String?
        let initialText: String
    }

    @Environment(\.scenePhase) private var scenePhase
    @State private var words: [String] = []
    @State private var searchText = ""
    @State private var wordDraft: WordDraft?
    @State private var statusBanner: String?
    @State private var showingClearConfirmation = false
    @State private var notificationObserver: DarwinNotificationObserver?

    private let store: EnglishUserWordsStore? = {
        guard let shared = KeyboardSettings.sharedDefaults() else { return nil }
        return EnglishUserWordsStore(defaults: shared)
    }()

    private var filteredWords: [String] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return words }
        return words.filter { $0.lowercased().contains(query) }
    }

    var body: some View {
        List {
            if let statusBanner {
                Section {
                    Label(statusBanner, systemImage: "checkmark.circle.fill")
                        .font(.subheadline)
                        .foregroundStyle(.green)
                }
            }

            if store == nil {
                Section {
                    ContentUnavailableView(
                        "Dictionary Unavailable",
                        systemImage: "exclamationmark.triangle",
                        description: Text("Shared dictionary storage could not be opened right now.")
                    )
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
                }
            } else if words.isEmpty {
                Section {
                    ContentUnavailableView(
                        "No Custom Words",
                        systemImage: "text.book.closed",
                        description: Text("Add names, slang, or custom spellings so OpenKeyboard suggests them and never autocorrects them. You can also tap “Add” in the keyboard bar while typing.")
                    )
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
                }
            } else if filteredWords.isEmpty {
                Section {
                    ContentUnavailableView.search(text: searchText)
                        .listRowBackground(Color.clear)
                }
            } else {
                Section("Custom Words (\(filteredWords.count))") {
                    ForEach(filteredWords, id: \.self) { word in
                        Button {
                            wordDraft = WordDraft(originalWord: word, initialText: word)
                        } label: {
                            HStack {
                                Text(word)
                                    .font(.body)
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Spacer()
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    .onDelete(perform: deleteWords)
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollDismissesKeyboard(.interactively)
        .searchable(text: $searchText, prompt: "Search words")
        .refreshable { reload() }
        .navigationTitle("Personal Dictionary")
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if !words.isEmpty {
                    Menu {
                        Button("Clear All Words", role: .destructive) {
                            showingClearConfirmation = true
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .accessibilityLabel("More actions")
                    }
                }

                Button {
                    wordDraft = WordDraft(originalWord: nil, initialText: "")
                } label: {
                    Image(systemName: "plus")
                        .accessibilityLabel("Add word")
                }
                .disabled(store == nil)
            }
        }
        .sheet(item: $wordDraft) { draft in
            WordEditorSheet(
                title: draft.originalWord == nil ? "Add Word" : "Edit Word",
                initialText: draft.initialText,
                onSave: { submitted in
                    saveWord(submitted, replacing: draft.originalWord)
                }
            )
            .presentationDetents([.height(250)])
        }
        .confirmationDialog(
            "Remove all custom English words?",
            isPresented: $showingClearConfirmation,
            titleVisibility: .visible
        ) {
            Button("Clear All Words", role: .destructive) {
                clearAll()
            }
            Button("Cancel", role: .cancel) {}
        }
        .onAppear {
            reload()
            if notificationObserver == nil {
                notificationObserver = DarwinNotificationObserver(
                    name: EnglishUserWordsStore.didChangeNotificationName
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
            words = []
            return
        }
        store.reload()
        words = store.displayWords
    }

    private func saveWord(_ text: String, replacing originalWord: String?) -> String? {
        guard let store else {
            return "Shared dictionary storage is unavailable."
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let originalWord, originalWord.lowercased() != trimmed.lowercased() {
            let result = store.add(trimmed)
            switch result {
            case .added(let saved):
                store.remove(originalWord)
                finishWordChange(saved, message: "Saved “\(saved)”.")
                return nil
            case .updatedCase(let updated):
                store.remove(originalWord)
                finishWordChange(updated, message: "Updated to “\(updated)”.")
                return nil
            case .duplicate:
                return "“\(trimmed)” is already in your dictionary."
            case .invalid:
                return "Use at least 2 letters (apostrophes allowed, no spaces or numbers)."
            }
        }

        switch store.add(trimmed) {
        case .added(let saved):
            finishWordChange(saved, message: "Added “\(saved)”.")
            return nil
        case .updatedCase(let updated):
            finishWordChange(updated, message: "Updated to “\(updated)”.")
            return nil
        case .duplicate:
            return "Already in your dictionary."
        case .invalid:
            return "Use at least 2 letters (apostrophes allowed, no spaces or numbers)."
        }
    }

    private func finishWordChange(_ word: String, message: String) {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !query.isEmpty && !word.lowercased().contains(query) {
            searchText = ""
        }
        reload()
        notifyKeyboardExtension()
        statusBanner = message
        Task {
            try? await Task.sleep(for: .seconds(3))
            if statusBanner == message {
                statusBanner = nil
            }
        }
    }

    private func deleteWords(at offsets: IndexSet) {
        guard let store else { return }
        let toDelete = offsets.compactMap { filteredWords.indices.contains($0) ? filteredWords[$0] : nil }
        for word in toDelete {
            store.remove(word)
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
}

private struct WordEditorSheet: View {
    let title: String
    let onSave: (String) -> String?

    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @State private var errorMessage: String?
    @FocusState private var isFocused: Bool

    init(title: String, initialText: String, onSave: @escaping (String) -> String?) {
        self.title = title
        self.onSave = onSave
        self._text = State(initialValue: initialText)
    }

    private var canSubmit: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Word (e.g. OpenKeyboard)", text: $text)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($isFocused)
                        .submitLabel(.done)
                        .onSubmit { submit() }
                        .onChange(of: text) {
                            if errorMessage != nil { errorMessage = nil }
                        }
                } footer: {
                    if let errorMessage {
                        Text(errorMessage)
                            .foregroundStyle(.red)
                    } else {
                        Text("Letters and apostrophes only (at least 2 letters). Capitalization is preserved.")
                    }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { submit() }
                        .fontWeight(.semibold)
                        .disabled(!canSubmit)
                }
            }
            .onAppear {
                isFocused = true
            }
        }
    }

    private func submit() {
        guard canSubmit else { return }
        if let error = onSave(text) {
            errorMessage = error
        } else {
            dismiss()
        }
    }
}

#Preview {
    NavigationStack {
        EnglishWordListView()
    }
}
