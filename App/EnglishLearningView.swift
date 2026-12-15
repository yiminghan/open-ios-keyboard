import KeyboardCore
import SwiftUI

struct EnglishLearningView: View {
    private static let sharedDefaults = KeyboardSettings.sharedDefaults()

    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(KeyboardSettings.Key.personalizedLearning, store: sharedDefaults)
    private var personalizedLearning = KeyboardSettings.defaultPersonalizedLearning

    @State private var learnedUnigramCount = 0
    @State private var learnedBigramPairCount = 0
    @State private var calibratedSampleCount = 0
    @State private var activePostureCount = 0
    @State private var statusBanner: String?
    @State private var showingResetPredictionsConfirmation = false
    @State private var showingResetCalibrationConfirmation = false
    @State private var lmObserver: DarwinNotificationObserver?
    @State private var spatialObserver: DarwinNotificationObserver?

    private let userLMStore: EnglishUserLanguageModelStore? = {
        guard let shared = KeyboardSettings.sharedDefaults() else { return nil }
        return EnglishUserLanguageModelStore(defaults: shared)
    }()

    private let spatialStore: SpatialOffsetStore? = {
        guard let shared = KeyboardSettings.sharedDefaults() else { return nil }
        return SpatialOffsetStore(defaults: shared)
    }()

    private var hasAnySharedStats: Bool {
        learnedUnigramCount > 0 || learnedBigramPairCount > 0 || calibratedSampleCount > 0
    }

    private var learnedWordsAndPhrasesSummary: String {
        let wordsLabel = learnedUnigramCount == 1 ? "word" : "words"
        let phrasesLabel = learnedBigramPairCount == 1 ? "phrase" : "phrases"
        return "\(learnedUnigramCount.formatted()) \(wordsLabel) · \(learnedBigramPairCount.formatted()) \(phrasesLabel)"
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

            Section {
                Toggle(isOn: $personalizedLearning) {
                    Label("Personalized Learning", systemImage: "sparkles")
                }
            } footer: {
                Text("Learns your frequent English phrases and adapts to your thumb tap offsets on device. Password, URL, and email fields are always excluded.")
            }

            if userLMStore == nil || spatialStore == nil {
                Section {
                    ContentUnavailableView(
                        "Learning Data Unavailable",
                        systemImage: "exclamationmark.triangle",
                        description: Text("Shared keyboard storage could not be opened right now.")
                    )
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
                }
            } else {
                Section {
                    LabeledContent("Learned Words & Phrases", value: learnedWordsAndPhrasesSummary)
                    LabeledContent("Calibrated Key Taps", value: calibratedSampleCount.formatted())
                    if activePostureCount > 0 {
                        LabeledContent(
                            "Calibrated Layouts",
                            value: "\(activePostureCount) of \(SpatialPosture.allCases.count)"
                        )
                    }
                } header: {
                    Text("Learned Data")
                } footer: {
                    if !hasAnySharedStats {
                        Text("Counts update as you type in English. Without Allow Full Access, learning still works offline inside the keyboard extension, but shared stats and resets here require Allow Full Access.")
                    } else {
                        Text("All adaptation data is stored locally on this device and never leaves your iPhone.")
                    }
                }

                Section {
                    Button("Reset Learned Predictions", role: .destructive) {
                        showingResetPredictionsConfirmation = true
                    }
                    .disabled(learnedUnigramCount == 0 && learnedBigramPairCount == 0)

                    Button("Reset Touch Calibration", role: .destructive) {
                        showingResetCalibrationConfirmation = true
                    }
                    .disabled(calibratedSampleCount == 0)
                } footer: {
                    Text("Resetting learned predictions keeps all words in your Personal Dictionary.")
                }
            }
        }
        .listStyle(.insetGrouped)
        .refreshable { reload() }
        .navigationTitle("English Typing Learning")
        .navigationBarTitleDisplayMode(.large)
        .confirmationDialog(
            "Reset learned English predictions?",
            isPresented: $showingResetPredictionsConfirmation,
            titleVisibility: .visible
        ) {
            Button("Reset Learned Predictions", role: .destructive) {
                resetLearnedPredictions()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("OpenKeyboard will forget learned word and phrase frequencies. Words saved in your Personal Dictionary will not be removed.")
        }
        .confirmationDialog(
            "Reset touch calibration?",
            isPresented: $showingResetCalibrationConfirmation,
            titleVisibility: .visible
        ) {
            Button("Reset Touch Calibration", role: .destructive) {
                resetTouchCalibration()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("OpenKeyboard will reset personal thumb tap offsets across all keyboard layouts and start recalibrating from scratch.")
        }
        .onAppear {
            reload()
            if lmObserver == nil {
                lmObserver = DarwinNotificationObserver(
                    name: EnglishUserLanguageModelStore.didChangeNotificationName
                ) {
                    reload()
                }
            }
            if spatialObserver == nil {
                spatialObserver = DarwinNotificationObserver(
                    name: SpatialOffsetStore.didChangeNotificationName
                ) {
                    reload()
                }
            }
        }
        .onDisappear {
            lmObserver = nil
            spatialObserver = nil
        }
        .onChange(of: scenePhase) {
            if scenePhase == .active {
                reload()
            }
        }
        .onChange(of: personalizedLearning) {
            notifyKeyboardExtension()
        }
    }

    private func reload() {
        if let userLMStore {
            userLMStore.reload()
            learnedUnigramCount = userLMStore.unigramCount
            learnedBigramPairCount = userLMStore.bigramPairCount
        } else {
            learnedUnigramCount = 0
            learnedBigramPairCount = 0
        }

        if let spatialStore {
            spatialStore.reload()
            calibratedSampleCount = spatialStore.totalSampleCount
            activePostureCount = spatialStore.activePostures.count
        } else {
            calibratedSampleCount = 0
            activePostureCount = 0
        }
    }

    private func resetLearnedPredictions() {
        userLMStore?.clear()
        reload()
        notifyKeyboardExtension()
        showBanner("Learned predictions reset.")
    }

    private func resetTouchCalibration() {
        spatialStore?.clear()
        reload()
        notifyKeyboardExtension()
        showBanner("Touch calibration reset.")
    }

    private func showBanner(_ message: String) {
        statusBanner = message
        Task {
            try? await Task.sleep(for: .seconds(3))
            if statusBanner == message {
                statusBanner = nil
            }
        }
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
        EnglishLearningView()
    }
}
