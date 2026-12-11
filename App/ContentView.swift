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
    @State private var text = ""
    @State private var previewPlayer = KeySoundPlayer()
    @State private var previewTask: Task<Void, Never>?

    private var autoCapitalizeBinding: Binding<Bool> {
        Binding(
            get: { autoCapitalize && !skipAllAutoCapitalization },
            set: { autoCapitalize = $0 }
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
                Section("Turn it on") {
                    Label("Open Settings for this app", systemImage: "1.circle")
                    Label("Tap Keyboards", systemImage: "2.circle")
                    Label("Switch on OpenKeyboard", systemImage: "3.circle")
                    Label("Switch on Allow Full Access to share settings", systemImage: "4.circle")
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            openURL(url)
                        }
                    }
                }

                Section {
                    Toggle("Auto-Capitalization", isOn: autoCapitalizeBinding)
                        .disabled(skipAllAutoCapitalization)
                    Toggle("Skip All Automatic Capitalization", isOn: $skipAllAutoCapitalization)
                } header: {
                    Text("Settings")
                } footer: {
                    Text(
                        "Auto-Capitalization turns shift on automatically for sentences and fields. "
                            + "Skip All Automatic Capitalization also stops autocorrect and suggestions "
                            + "from capitalizing words like “i” or “monday”. Sharing settings requires Allow Full Access."
                    )
                }

                Section {
                    Picker("Wide-Screen Layout", selection: keyboardAlignmentBinding) {
                        Text("Full Width").tag(KeyboardAlignment.full)
                        Text("Left").tag(KeyboardAlignment.left)
                        Text("Right").tag(KeyboardAlignment.right)
                    }
                } header: {
                    Text("One-Handed Mode")
                } footer: {
                    Text(
                        "Shift the keyboard to the left or right on wide screens so it stays within one-hand reach. "
                            + "You can also switch directly from the keyboard."
                    )
                }

                Section {
                    Picker("Switch", selection: keySoundBinding) {
                        Text(KeySound.off.displayName).tag(KeySound.off)
                        Section("Subtle & Soft") {
                            ForEach(KeySound.allCases.filter { $0.category == .subtle }, id: \.self) { sound in
                                VStack(alignment: .leading) {
                                    Text(sound.displayName)
                                    Text(sound.summary)
                                }
                                .tag(sound)
                            }
                        }
                        Section("Creamy & Nutty") {
                            ForEach(KeySound.allCases.filter { $0.category == .creamy }, id: \.self) { sound in
                                VStack(alignment: .leading) {
                                    Text(sound.displayName)
                                    Text(sound.summary)
                                }
                                .tag(sound)
                            }
                        }
                        Section("Classic Mechanical") {
                            ForEach(KeySound.allCases.filter { $0.category == .classic }, id: \.self) { sound in
                                VStack(alignment: .leading) {
                                    Text(sound.displayName)
                                    Text(sound.summary)
                                }
                                .tag(sound)
                            }
                        }
                    }
                    .pickerStyle(.menu)
                    if keySound != .off {
                        HStack(spacing: 12) {
                            Slider(value: $keySoundVolume, in: 0...1) {
                                Text("Volume")
                            } minimumValueLabel: {
                                Image(systemName: "speaker.fill")
                            } maximumValueLabel: {
                                Image(systemName: "speaker.wave.3.fill")
                            } onEditingChanged: { isEditing in
                                if !isEditing {
                                    playKeySoundPreview()
                                }
                            }
                            .foregroundStyle(.secondary)
                            Button {
                                playKeySoundPreview()
                            } label: {
                                Image(systemName: "play.circle.fill")
                                    .imageScale(.large)
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Preview switch sound")
                        }
                    }
                } header: {
                    Text("Key Sounds")
                } footer: {
                    Text(
                        keySound == .off
                            ? "Key sounds follow the silent switch and media volume, and require Allow Full Access."
                            : "\(keySound.summary). Key sounds follow the silent switch and media volume, and require Allow Full Access."
                    )
                }

                Section {
                    TextField("Type here", text: $text, axis: .vertical)
                        .lineLimit(3...8)
                } header: {
                    Text("Try it")
                } footer: {
                    Text("Hold the globe key to switch to OpenKeyboard.")
                }

                Section("Acknowledgements") {
                    Text("""
                        Word suggestions use a list built from \
                        [wordfreq](https://github.com/rspeer/wordfreq) by Robyn Speer, with spellings \
                        from [SCOWL](https://wordlist.aspell.net) by Kevin Atkinson. wordfreq includes \
                        data from OpenSubtitles, Google Books Ngrams, Wikipedia, and SUBTLEX, which is \
                        freely available data by Marc Brysbaert and colleagues. The word list is shared \
                        under [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/).
                        """)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    NavigationLink("All Acknowledgements") {
                        AcknowledgementsView()
                    }
                }
            }
            .navigationTitle("OpenKeyboard")
            .onChange(of: autoCapitalize) { notifySettingsChanged() }
            .onChange(of: skipAllAutoCapitalization) { notifySettingsChanged() }
            .onChange(of: keyboardAlignmentRawValue) { notifySettingsChanged() }
            .onChange(of: keySoundRawValue) {
                notifySettingsChanged()
                playKeySoundPreview()
            }
            .onChange(of: keySoundVolume) { notifySettingsChanged() }
        }
    }

    /// Types a short word with the selected switch.
    private func playKeySoundPreview() {
        previewTask?.cancel()
        previewPlayer.configure(sound: keySound, volume: keySoundVolume)
        previewPlayer.activate()
        guard keySound != .off else { return }
        let player = previewPlayer
        let hasRelease = keySound.hasReleaseSound
        previewTask = Task {
            let keys: [(KeySoundKeyClass, Duration)] = [
                (.regular, .milliseconds(95)),
                (.regular, .milliseconds(85)),
                (.regular, .milliseconds(105)),
                (.regular, .milliseconds(90)),
                (.space, .milliseconds(120)),
                (.regular, .milliseconds(90)),
                (.regular, .milliseconds(100)),
                (.enter, .milliseconds(0)),
            ]
            for (keyClass, gap) in keys {
                player.play(.down, keyClass: keyClass)
                if hasRelease {
                    try? await Task.sleep(for: .milliseconds(55))
                    guard !Task.isCancelled else { return }
                    player.play(.up, keyClass: keyClass)
                    try? await Task.sleep(for: gap)
                } else {
                    try? await Task.sleep(for: gap + .milliseconds(35))
                }
                guard !Task.isCancelled else { return }
            }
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
