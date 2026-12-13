import KeyboardCore
import SwiftUI

struct EnglishWordListView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var words: [String] = []
    @State private var newWord = ""
    @State private var searchText = ""
    @State private var feedbackMessage: String?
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

    private var canAddNewWord: Bool {
        !newWord.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: "plus")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.secondary)
                        TextField("Add word…", text: $newWord)
                            .font(.subheadline)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .submitLabel(.done)
                            .onSubmit { addWord() }
                            .onChange(of: newWord) {
                                if feedbackMessage != nil { feedbackMessage = nil }
                            }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                    Button("Add") {
                        addWord()
                    }
                    .font(.subheadline.weight(.semibold))
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(!canAddNewWord)
                }

                if let feedbackMessage {
                    Text(feedbackMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                }

                if !words.isEmpty {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        TextField("Search words", text: $searchText)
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
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 4)
            .padding(.bottom, 6)

            List {
                if words.isEmpty {
                    Section {
                        ContentUnavailableView(
                            "No Custom Words",
                            systemImage: "text.book.closed"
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
                            Text(word)
                                .font(.body)
                                .lineLimit(1)
                        }
                        .onDelete(perform: deleteWords)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .contentMargins(.top, words.isEmpty ? nil : 4, for: .scrollContent)
            .scrollDismissesKeyboard(.interactively)
            .refreshable { reload() }
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("English Word List")
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            if !words.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Clear All", role: .destructive) {
                        showingClearConfirmation = true
                    }
                }
            }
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

    private func addWord() {
        guard let store else { return }
        switch store.add(newWord) {
        case .added:
            newWord = ""
            feedbackMessage = nil
            reload()
            notifyKeyboardExtension()
        case .updatedCase(let updated):
            newWord = ""
            feedbackMessage = "Updated capitalization to “\(updated)”."
            reload()
            notifyKeyboardExtension()
        case .duplicate:
            feedbackMessage = "Already in your word list."
        case .invalid:
            feedbackMessage = "Use at least 2 letters (apostrophes allowed, no spaces or numbers)."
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

#Preview {
    NavigationStack {
        EnglishWordListView()
    }
}
