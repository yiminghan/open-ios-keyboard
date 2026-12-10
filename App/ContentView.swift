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
    @State private var text = ""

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
