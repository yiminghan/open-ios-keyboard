import KeyboardCore
import SwiftUI

struct ContentView: View {
    private static let sharedDefaults = KeyboardSettings.sharedDefaults()

    @Environment(\.openURL) private var openURL
    @AppStorage(KeyboardSettings.Key.autoCapitalize, store: sharedDefaults)
    private var autoCapitalize = false
    @AppStorage(KeyboardSettings.Key.skipAllAutoCapitalization, store: sharedDefaults)
    private var skipAllAutoCapitalization = false
    @AppStorage(KeyboardSettings.Key.keyboardAlignment, store: sharedDefaults)
    private var keyboardAlignmentRawValue = KeyboardAlignment.full.rawValue
    @AppStorage(KeyboardSettings.Key.keySound, store: sharedDefaults)
    private var keySoundRawValue = KeyboardSettings.defaultKeySound.rawValue
    @AppStorage(KeyboardSettings.Key.keySoundVolume, store: sharedDefaults)
    private var keySoundVolume = KeyboardSettings.defaultKeySoundVolume
    @AppStorage(KeyboardSettings.Key.mechanicalKeycaps, store: sharedDefaults)
    private var mechanicalKeycaps = KeyboardSettings.defaultMechanicalKeycaps
    @Environment(\.scenePhase) private var scenePhase
    @State private var keyboardEnabled = Self.isKeyboardEnabled
    @State private var text = ""
    @State private var learnedChineseCount = 0
    @State private var englishUserWordsCount = 0
    @State private var preferencesObserver: DarwinNotificationObserver?
    @State private var englishWordsObserver: DarwinNotificationObserver?

    private static var isKeyboardEnabled: Bool {
        guard let host = Bundle.main.bundleIdentifier else { return false }
        let identifier = host + ".Keyboard"
        return UserDefaults.standard.stringArray(forKey: "AppleKeyboards")?.contains {
            $0 == identifier || $0.hasPrefix(identifier + "-")
        } == true
    }

    private enum Capitalization {
        case never, words, sentences
    }

    private var capitalization: Binding<Capitalization> {
        Binding(
            get: { skipAllAutoCapitalization ? .never : (autoCapitalize ? .sentences : .words) },
            set: { mode in
                skipAllAutoCapitalization = mode == .never
                autoCapitalize = mode == .sentences
            }
        )
    }

    private var keyboardAlignmentBinding: Binding<KeyboardAlignment> {
        Binding(
            get: { KeyboardAlignment(rawValue: keyboardAlignmentRawValue) ?? .full },
            set: { keyboardAlignmentRawValue = $0.rawValue }
        )
    }

    private var keySound: KeySound {
        KeySound(rawValue: keySoundRawValue) ?? KeyboardSettings.defaultKeySound
    }

    private var keySoundBinding: Binding<KeySound> {
        Binding(
            get: { keySound },
            set: { keySoundRawValue = $0.rawValue }
        )
    }

    var body: some View {
        NavigationStack {
            Form {
                if !keyboardEnabled {
                    Section("Set up OpenKeyboard") {
                        VStack(alignment: .leading, spacing: 12) {
                            Label("Tap Keyboards in Settings.", systemImage: "1.circle")
                            Label("Turn on OpenKeyboard.", systemImage: "2.circle")
                            Label("Allow Full Access to sync settings and play sounds.", systemImage: "3.circle")
                            Button {
                                if let url = URL(string: UIApplication.openSettingsURLString) {
                                    openURL(url)
                                }
                            } label: {
                                Text("Open Settings").frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.large)
                        }
                        .padding(.vertical, 6)
                    }
                }

                Section("Look & Sound") {
                    NavigationLink {
                        KeySoundPickerView(selectedSound: keySoundBinding, volume: $keySoundVolume)
                    } label: {
                        LabeledContent {
                            Text(keySound.displayName)
                        } label: {
                            Label("Key Sounds", systemImage: "waveform")
                        }
                    }
                    Toggle(isOn: $mechanicalKeycaps) {
                        Label("Mechanical Keycaps", systemImage: "keyboard")
                    }
                    NavigationLink {
                        StickerStudioView()
                    } label: {
                        Label("Stickers", systemImage: "sparkles.rectangle.stack")
                    }
                }

                Section("Typing") {
                    Picker(selection: capitalization) {
                        Text("Off").tag(Capitalization.never)
                        Text("Words Only").tag(Capitalization.words)
                        Text("Words & Sentences").tag(Capitalization.sentences)
                    } label: {
                        Label("Capitalization", systemImage: "textformat")
                    }
                    Picker(selection: keyboardAlignmentBinding) {
                        Text("Full Width").tag(KeyboardAlignment.full)
                        Text("Left").tag(KeyboardAlignment.left)
                        Text("Right").tag(KeyboardAlignment.right)
                    } label: {
                        Label("Wide-Screen Layout", systemImage: "rectangle.split.3x1")
                    }
                }

                Section("Languages") {
                    NavigationLink {
                        EnglishWordListView()
                    } label: {
                        LabeledContent {
                            if englishUserWordsCount > 0 {
                                Text("\(englishUserWordsCount)")
                                    .foregroundStyle(.secondary)
                            }
                        } label: {
                            Label("English Word List", systemImage: "text.book.closed")
                        }
                    }
                    NavigationLink {
                        ChinesePreferencesView()
                    } label: {
                        LabeledContent {
                            if learnedChineseCount > 0 {
                                Text("\(learnedChineseCount)")
                                    .foregroundStyle(.secondary)
                            }
                        } label: {
                            Label("9-Key Preferences", systemImage: "character.book.closed")
                        }
                    }
                }

                if keyboardEnabled {
                    Section {
                        TextField("Try your keyboard", text: $text, axis: .vertical)
                            .lineLimit(2...5)
                            .accessibilityHint("Hold the globe key to switch to OpenKeyboard.")
                    }
                }

                Section {
                    NavigationLink("Acknowledgements") {
                        AcknowledgementsView()
                    }
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("OpenKeyboard")
            .onAppear {
                refreshDictionaryCounts()
                if preferencesObserver == nil {
                    preferencesObserver = DarwinNotificationObserver(
                        name: PinyinNineKeyPreferenceStore.didChangeNotificationName
                    ) {
                        refreshDictionaryCounts()
                    }
                }
                if englishWordsObserver == nil {
                    englishWordsObserver = DarwinNotificationObserver(
                        name: EnglishUserWordsStore.didChangeNotificationName
                    ) {
                        refreshDictionaryCounts()
                    }
                }
            }
            .onDisappear {
                preferencesObserver = nil
                englishWordsObserver = nil
            }
            .onChange(of: scenePhase) {
                if scenePhase == .active {
                    keyboardEnabled = Self.isKeyboardEnabled
                    refreshDictionaryCounts()
                }
            }
            .onChange(of: autoCapitalize) { notifySettingsChanged() }
            .onChange(of: skipAllAutoCapitalization) { notifySettingsChanged() }
            .onChange(of: keyboardAlignmentRawValue) { notifySettingsChanged() }
            .onChange(of: keySoundRawValue) { notifySettingsChanged() }
            .onChange(of: keySoundVolume) { notifySettingsChanged() }
            .onChange(of: mechanicalKeycaps) { notifySettingsChanged() }
        }
    }

    private func refreshDictionaryCounts() {
        guard let sharedDefaults = Self.sharedDefaults else {
            learnedChineseCount = 0
            englishUserWordsCount = 0
            return
        }
        learnedChineseCount = PinyinNineKeyPreferenceStore(defaults: sharedDefaults).allPreferences.count
        englishUserWordsCount = EnglishUserWordsStore(defaults: sharedDefaults).allWords.count
    }

    /// Types a short word with the selected switch.
    private func notifySettingsChanged() {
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
    ContentView()
}
