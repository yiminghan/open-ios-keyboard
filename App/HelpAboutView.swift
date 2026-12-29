import SwiftUI

struct HelpAboutView: View {
    @Environment(\.openURL) private var openURL

    let keyboardEnabled: Bool

    private var appVersion: String {
        let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String
        if let build, !build.isEmpty, build != short {
            return "\(short) (\(build))"
        }
        return short
    }

    var body: some View {
        List {
            Section("Set Up OpenKeyboard") {
                VStack(alignment: .leading, spacing: 10) {
                    Label("Open Settings and tap Keyboards.", systemImage: "1.circle.fill")
                    Label("Turn on OpenKeyboard.", systemImage: "2.circle.fill")
                    Label("Turn on Allow Full Access for sounds, keycaps, and stickers.", systemImage: "3.circle.fill")
                }
                .font(.subheadline)
                .padding(.vertical, 4)

                Text("If you don't see Keyboards right away, go to Settings → General → Keyboard → Keyboards → Add New Keyboard… → OpenKeyboard.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                Button {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        openURL(url)
                    }
                } label: {
                    Label("Open iOS Settings", systemImage: "gear")
                }
            }

            Section("Switching Keyboards & Languages") {
                VStack(alignment: .leading, spacing: 8) {
                    Label("Hold 🌐 to switch between OpenKeyboard and your other iOS keyboards.", systemImage: "globe")
                    Label("Tap 🌐 inside OpenKeyboard to switch between English and Chinese 9-Key.", systemImage: "character.bubble")
                }
                .font(.subheadline)
                .padding(.vertical, 4)
            }

            Section("Full Access & Privacy") {
                LabeledContent("Keyboard Enabled", value: keyboardEnabled ? "Yes" : "Not Yet")

                Text("You can type with OpenKeyboard without Full Access. Turning on Allow Full Access lets the keyboard read your saved settings, play key sounds, sync custom dictionaries, copy stickers, and run Quick Actions. Typing works offline. If voice dictation is set to Cloud, what you say or type to Quick Actions is sent to OpenAI to work out what you want. Your contacts never are.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section("About") {
                LabeledContent("Version", value: appVersion)
                NavigationLink("Acknowledgements") {
                    AcknowledgementsView()
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Help & About")
        .navigationBarTitleDisplayMode(.large)
    }
}

#Preview {
    NavigationStack {
        HelpAboutView(keyboardEnabled: true)
    }
}
