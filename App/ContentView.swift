import SwiftUI

/// The host app only exists to carry the keyboard extension: it explains how
/// to turn the keyboard on and gives you a field to try it in.
struct ContentView: View {
    @Environment(\.openURL) private var openURL
    @State private var text = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("Turn it on") {
                    Label("Open Settings for this app", systemImage: "1.circle")
                    Label("Tap Keyboards", systemImage: "2.circle")
                    Label("Switch on OpenKeyboard", systemImage: "3.circle")
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            openURL(url)
                        }
                    }
                }

                Section {
                    TextField("Type here", text: $text, axis: .vertical)
                        .lineLimit(3...8)
                } header: {
                    Text("Try it")
                } footer: {
                    Text("Hold the globe key to switch to OpenKeyboard.")
                }

                Section {
                    NavigationLink("Acknowledgements") {
                        AcknowledgementsView()
                    }
                }
            }
            .navigationTitle("OpenKeyboard")
        }
    }
}

#Preview {
    ContentView()
}
