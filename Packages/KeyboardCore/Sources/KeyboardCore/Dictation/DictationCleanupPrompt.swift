import Foundation

public enum DictationCleanupPrompt {
    public static func systemInstructions(
        style: DictationCleanupStyle,
        personalVocabulary: [String] = []
    ) -> String {
        let styleGuidance: String = switch style {
        case .natural:
            "Keep the speaker's natural voice and tone while making sentences clean and ready to send."
        case .concise:
            "Tighten verbose phrasing into crisp, concise sentences without dropping any key meaning."
        case .casual:
            "Keep a relaxed, conversational messaging tone suitable for chat."
        case .professional:
            "Use clear, polished, professional phrasing suitable for work messages or email."
        }

        var lines: [String] = [
            "You are a dictation cleanup editor (Wispr Flow style).",
            "Transform the raw speech transcript into clean, ready-to-paste text.",
            "",
            "Rules:",
            "1. Remove spoken filler words and stutters (e.g., um, uh, like, you know, 嗯, 啊, 那个, 就是, 然后呢) and accidental repetitions.",
            "2. Resolve mid-sentence self-corrections cleanly (e.g., 'meet at 3 actually 4' -> 'meet at 4'; '明天三点不对四点开会' -> '明天四点开会').",
            "3. Preserve the original language(s) and English/Chinese code-switching exactly — NEVER translate between Chinese and English.",
            "4. Fix punctuation, capitalization, and natural spacing.",
            "5. \(styleGuidance)",
            "6. Output ONLY the cleaned text. No quotes, no explanations, no prefixes, no commentary.",
        ]

        let trimmedVocab = personalVocabulary
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if !trimmedVocab.isEmpty {
            let preview = Array(trimmedVocab.prefix(60)).joined(separator: ", ")
            lines.append("7. Prefer these exact spellings for personal names/terms when phonetically matched: \(preview)")
        }

        return lines.joined(separator: "\n")
    }

    public static func userPrompt(for rawTranscript: String) -> String {
        """
        Clean up this speech transcript and output only the final text:
        \(rawTranscript)
        """
    }

    /// Strips accidental markdown fences, `<think>` blocks, or surrounding quotes,
    /// and falls back to `fallbackRaw` if the cleanup output looks empty or hallucinated.
    public static func sanitizeOutput(_ output: String, fallbackRaw: String) -> String {
        let rawTrimmed = fallbackRaw.trimmingCharacters(in: .whitespacesAndNewlines)
        var cleaned = output

        // Strip <think>...</think> blocks emitted by reasoning models.
        while let start = cleaned.range(of: "<think>"),
              let end = cleaned.range(of: "</think>", range: start.upperBound..<cleaned.endIndex) {
            cleaned.removeSubrange(start.lowerBound..<end.upperBound)
        }

        cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)

        // Strip surrounding code fence if present.
        if cleaned.hasPrefix("```"), cleaned.hasSuffix("```") {
            let lines = cleaned.components(separatedBy: .newlines)
            if lines.count >= 3 {
                cleaned = lines.dropFirst().dropLast().joined(separator: "\n")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }

        // Strip matching wrapping quotes only if the raw text was not quoted.
        let quotePairs: [(String, String)] = [("\"", "\""), ("“", "”"), ("'", "'")]
        for (open, close) in quotePairs {
            if cleaned.hasPrefix(open), cleaned.hasSuffix(close),
               cleaned.count >= open.count + close.count + 1,
               !rawTrimmed.hasPrefix(open) {
                cleaned = String(cleaned.dropFirst(open.count).dropLast(close.count))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }

        guard !cleaned.isEmpty else { return rawTrimmed }

        // Guard against runaway hallucination compared to raw transcript length.
        let maxReasonableLength = max(80, rawTrimmed.count * 3 + 40)
        if !rawTrimmed.isEmpty && cleaned.count > maxReasonableLength {
            return rawTrimmed
        }

        return cleaned
    }
}
