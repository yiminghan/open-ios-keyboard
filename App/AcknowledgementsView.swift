import SwiftUI

struct AcknowledgementsView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Word Suggestions").font(.headline)
                Text("""
                    Word suggestions use a list built from \
                    [wordfreq](https://github.com/rspeer/wordfreq) by Robyn Speer, with spellings \
                    from [SCOWL](https://wordlist.aspell.net) by Kevin Atkinson. wordfreq includes \
                    data from OpenSubtitles, Google Books Ngrams, Wikipedia, and SUBTLEX, which is \
                    freely available data by Marc Brysbaert and colleagues. The word list is shared \
                    under [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/).
                    """)
                Divider()
                Text(Self.bundledNoticeText)
            }
            .font(.footnote)
            .textSelection(.enabled)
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
