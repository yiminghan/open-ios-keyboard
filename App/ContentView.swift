import KeyboardCore
import SwiftUI

struct ContentView: View {
    private static let sharedDefaults = KeyboardSettings.sharedDefaults()

    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase

    @AppStorage(KeyboardSettings.Key.autoCapitalize, store: sharedDefaults)
    private var autoCapitalize = KeyboardSettings.defaultAutoCapitalize
    @AppStorage(KeyboardSettings.Key.skipAllAutoCapitalization, store: sharedDefaults)
    private var skipAllAutoCapitalization = false
    @AppStorage(KeyboardSettings.Key.predictiveText, store: sharedDefaults)
    private var predictiveText = KeyboardSettings.defaultPredictiveText
    @AppStorage(KeyboardSettings.Key.autoSwitchForOneTimeCode, store: sharedDefaults)
    private var autoSwitchForOneTimeCode = KeyboardSettings.defaultAutoSwitchForOneTimeCode
    @AppStorage(KeyboardSettings.Key.keySound, store: sharedDefaults)
    private var keySoundRawValue = KeyboardSettings.defaultKeySound.rawValue
    @AppStorage(KeyboardSettings.Key.keySoundVolume, store: sharedDefaults)
    private var keySoundVolume = KeyboardSettings.defaultKeySoundVolume
    @AppStorage(KeyboardSettings.Key.mechanicalKeycaps, store: sharedDefaults)
    private var mechanicalKeycaps = KeyboardSettings.defaultMechanicalKeycaps
    @AppStorage(KeyboardSettings.Key.mechanicalThemeSound, store: sharedDefaults)
    private var mechanicalThemeSoundRawValue = KeyboardSettings.defaultKeySound.rawValue
    @AppStorage(DictationSettings.Key.engine, store: sharedDefaults)
    private var dictationEngineRawValue = DictationEngineKind.cloud.rawValue
    @AppStorage(DictationSettings.Key.isEnabled, store: sharedDefaults)
    private var dictationEnabled = true

    @State private var quickActions = QuickActionCoordinator.shared
    @State private var timers = RunningTimers()
    @State private var keyboardEnabled = Self.isKeyboardEnabled
    @State private var text = ""
    @FocusState private var isTesting: Bool

    private static var isKeyboardEnabled: Bool {
        guard let host = Bundle.main.bundleIdentifier else { return false }
        let identifier = host + ".Keyboard"
        return UserDefaults.standard.stringArray(forKey: "AppleKeyboards")?.contains {
            $0 == identifier || $0.hasPrefix(identifier + "-")
        } == true
    }

    private var autoCapitalizationBinding: Binding<Bool> {
        Binding(
            get: { autoCapitalize && !skipAllAutoCapitalization },
            set: { enabled in
                autoCapitalize = enabled
                skipAllAutoCapitalization = !enabled
            }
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

    private var mechanicalThemeSound: KeySound {
        if let stored = KeySound(rawValue: mechanicalThemeSoundRawValue), stored != .off {
            return stored
        }
        return keySound == .off ? KeyboardSettings.defaultKeySound : keySound
    }

    private var mechanicalThemeSoundBinding: Binding<KeySound> {
        Binding(
            get: { mechanicalThemeSound },
            set: { newSound in
                if newSound != .off {
                    mechanicalThemeSoundRawValue = newSound.rawValue
                }
            }
        )
    }

    private var styleAndSoundSummary: String {
        switch (mechanicalKeycaps, keySound) {
        case (true, .off):
            return "Mechanical · Muted"
        case (true, let sound):
            return "Mechanical · \(sound.displayName)"
        case (false, .off):
            return "Off"
        case (false, let sound):
            return sound.displayName
        }
    }

    private var dictationSummary: String {
        guard dictationEnabled else { return "Off" }
        let engine = DictationEngineKind(rawValue: dictationEngineRawValue) ?? .cloud
        return engine.displayName
    }

    var body: some View {
        NavigationStack {
            Form {
                if !timers.items.isEmpty { RunningTimersSection(timers: timers) }

                if !keyboardEnabled {
                    setupSection
                } else {
                    tryKeyboardSection
                }

                Section("Personalize") {
                    NavigationLink {
                        KeySoundPickerView(
                            selectedSound: keySoundBinding,
                            mechanicalThemeSound: mechanicalThemeSoundBinding,
                            mechanicalKeycaps: $mechanicalKeycaps,
                            volume: $keySoundVolume
                        )
                    } label: {
                        LabeledContent {
                            Text(styleAndSoundSummary)
                                .lineLimit(1)
                        } label: {
                            Label("Style & Sound", systemImage: "waveform")
                        }
                    }

                    NavigationLink {
                        StickerStudioView()
                    } label: {
                        Label("Stickers", systemImage: "sparkles.rectangle.stack")
                    }
                }

                Section {
                    NavigationLink {
                        DictationSettingsView()
                    } label: {
                        LabeledContent {
                            Text(dictationSummary)
                                .lineLimit(1)
                        } label: {
                            Label("Voice Dictation", systemImage: "mic.fill")
                        }
                    }
                    NavigationLink {
                        QuickActionsView()
                    } label: {
                        Label("Quick Actions", systemImage: "bolt.fill")
                    }
                    Toggle(isOn: autoCapitalizationBinding) {
                        Label("Auto-Capitalization", systemImage: "textformat")
                    }

                    Toggle(isOn: $predictiveText) {
                        Label("Predictive Text", systemImage: "text.bubble")
                    }

                    Toggle(isOn: $autoSwitchForOneTimeCode) {
                        Label("Auto-Switch for Verification Codes", systemImage: "checkmark.shield")
                    }

                    NavigationLink {
                        EnglishWordListView()
                    } label: {
                        Label("Personal Dictionary", systemImage: "text.book.closed")
                    }

                    NavigationLink {
                        EnglishLearningView()
                    } label: {
                        Label("English Typing Learning", systemImage: "sparkles")
                    }

                    NavigationLink {
                        ChinesePreferencesView()
                    } label: {
                        Label("Chinese 9-Key Learning", systemImage: "character.book.closed")
                    }
                } header: {
                    Text("Typing")
                } footer: {
                    Text("Automatically switches to the next keyboard on verification code fields so iOS can AutoFill SMS codes.")
                }

                Section {
                    NavigationLink {
                        HelpAboutView(keyboardEnabled: keyboardEnabled)
                    } label: {
                        Label("Help & About", systemImage: "questionmark.circle")
                    }
                }
            }
            .animation(.default, value: timers.items.map(\.id))
            .task { await timers.watch() }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("OpenKeyboard")
            .navigationDestination(isPresented: $quickActions.isShowingSettings) {
                QuickActionsView()
            }
            .onAppear {
                keyboardEnabled = Self.isKeyboardEnabled
            }
            .onChange(of: scenePhase) {
                if scenePhase == .active {
                    keyboardEnabled = Self.isKeyboardEnabled
                }
            }
            .onChange(of: autoCapitalize) { notifySettingsChanged() }
            .onChange(of: skipAllAutoCapitalization) { notifySettingsChanged() }
            .onChange(of: predictiveText) { notifySettingsChanged() }
            .onChange(of: autoSwitchForOneTimeCode) { notifySettingsChanged() }
            .onChange(of: keySoundRawValue) { notifySettingsChanged() }
            .onChange(of: keySoundVolume) { notifySettingsChanged() }
            .onChange(of: mechanicalKeycaps) { notifySettingsChanged() }
            .onChange(of: mechanicalThemeSoundRawValue) { notifySettingsChanged() }
        }
    }

    private var setupSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 14) {
                Text("Get Started")
                    .font(.headline)

                VStack(alignment: .leading, spacing: 10) {
                    Label("Open Settings and tap Keyboards.", systemImage: "1.circle.fill")
                    Label("Turn on OpenKeyboard.", systemImage: "2.circle.fill")
                    Label("Allow Full Access for key sounds, keycaps, and stickers.", systemImage: "3.circle.fill")
                }
                .font(.subheadline)
                .foregroundStyle(.primary)

                Button {
                    openSettings()
                } label: {
                    Text("Open Settings")
                        .fontWeight(.semibold)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)

                Text("You can also type without Full Access. OpenKeyboard works offline.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 6)
        }
    }

    private var tryKeyboardSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 8) {
                    TextField("Try typing with OpenKeyboard…", text: $text, axis: .vertical)
                        .lineLimit(1...4)
                        .focused($isTesting)

                    if !text.isEmpty {
                        Button {
                            text = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.tertiary)
                                .frame(minWidth: 28, minHeight: 28)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Clear test text")
                    }
                }

                if isTesting {
                    HStack {
                        Spacer()
                        Button("Done") {
                            isTesting = false
                        }
                        .font(.subheadline.weight(.semibold))
                    }
                }
            }
        } header: {
            Text("Try OpenKeyboard")
        } footer: {
            Text("Hold 🌐 to switch keyboards, or tap 🌐 to switch between English and Chinese.")
        }
    }

    private func openSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) {
            openURL(url)
        }
    }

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
