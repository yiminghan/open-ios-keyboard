import SwiftUI

struct AcknowledgementsView: View {
    var body: some View {
        ScrollView {
            Text(Self.bundledNoticeText)
                .font(.footnote)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
        }
        .navigationTitle("Acknowledgements")
        .navigationBarTitleDisplayMode(.inline)
    }

    // Bundled via symlinks to the repo's NOTICE files.
    private static let bundledNoticeText = ["Acknowledgements", "Apache-2.0"]
        .compactMap { Bundle.main.url(forResource: $0, withExtension: "txt") }
        .compactMap { try? String(contentsOf: $0, encoding: .utf8) }
        .joined(separator: "\n\n")
}
