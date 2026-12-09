import SwiftUI

/// Shows the attribution and licence text that must ship with the app.
/// `Acknowledgements.txt` and `Apache-2.0.txt` are symlinks to the repo's
/// NOTICE files; the build copies their contents into the bundle.
struct AcknowledgementsView: View {
    var body: some View {
        ScrollView {
            Text(Self.text)
                .font(.footnote)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
        }
        .navigationTitle("Acknowledgements")
        .navigationBarTitleDisplayMode(.inline)
    }

    private static let text = ["Acknowledgements", "Apache-2.0"]
        .compactMap { Bundle.main.url(forResource: $0, withExtension: "txt") }
        .compactMap { try? String(contentsOf: $0, encoding: .utf8) }
        .joined(separator: "\n\n")
}
