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
                Text(Self.cleanedNoticeText)
            }
            .font(.footnote)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
        }
        .navigationTitle("Acknowledgements")
        .navigationBarTitleDisplayMode(.inline)
    }

    // Bundled via symlinks to the repo's NOTICE files; strips internal repository paths for user display.
    private static let cleanedNoticeText: String = {
        let raw = ["Acknowledgements", "Apache-2.0"]
            .compactMap { Bundle.main.url(forResource: $0, withExtension: "txt") }
            .compactMap { try? String(contentsOf: $0, encoding: .utf8) }
            .joined(separator: "\n\n")
        return raw
            .replacingOccurrences(
                of: #"\n\nThe unmodified source file and its licence are in\nTools/pinyin/sources/aosp-pinyinime/\. The converted data is\nPackages/KeyboardCore/Sources/KeyboardCore/Resources/pinyin\.dict, built by\nTools/pinyin/build_dictionary\.py with the corrections in\nTools/pinyin/overrides\.txt\."#,
                with: "",
                options: .regularExpression
            )
            .replacingOccurrences(
                of: #" Built by\n  Tools/emoji/build_emoji_data\.py\."#,
                with: "",
                options: .regularExpression
            )
            .replacingOccurrences(
                of: #" Built by Tools/english/build_ngram_lm\.py\."#,
                with: "",
                options: .regularExpression
            )
    }()
}
