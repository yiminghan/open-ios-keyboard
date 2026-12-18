import Foundation
import FoundationModels
import KeyboardCore

struct DictationCleanupResult: Sendable {
    let text: String
    let didModify: Bool
}

enum DictationCleanupEngine {
    /// Polishes raw speech transcripts: uses OpenAI when Cloud mode is active (with on-device fallback),
    /// or Apple Intelligence directly when On-Device mode is active.
    static func clean(
        rawTranscript: String,
        settings: DictationSettings,
        personalVocabulary: [String],
        openAIAPIKey: String
    ) async -> DictationCleanupResult {
        let trimmedRaw = rawTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard settings.smartCleanup, !trimmedRaw.isEmpty else {
            return DictationCleanupResult(text: trimmedRaw, didModify: false)
        }

        if settings.engine == .cloud {
            let key = openAIAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
            if !key.isEmpty,
               let cleaned = await cleanWithOpenAI(
                   raw: trimmedRaw,
                   style: settings.cleanupStyle,
                   personalVocabulary: personalVocabulary,
                   apiKey: key
               ) {
                return DictationCleanupResult(text: cleaned, didModify: cleaned != trimmedRaw)
            }
        }

        if let cleaned = await cleanWithAppleIntelligence(
            raw: trimmedRaw,
            style: settings.cleanupStyle,
            personalVocabulary: personalVocabulary
        ) {
            return DictationCleanupResult(text: cleaned, didModify: cleaned != trimmedRaw)
        }

        return DictationCleanupResult(text: trimmedRaw, didModify: false)
    }

    private static func cleanWithAppleIntelligence(
        raw: String,
        style: DictationCleanupStyle,
        personalVocabulary: [String]
    ) async -> String? {
        guard case .available = SystemLanguageModel.default.availability else {
            return nil
        }

        do {
            let instructions = DictationCleanupPrompt.systemInstructions(
                style: style,
                personalVocabulary: personalVocabulary
            )
            let session = LanguageModelSession(instructions: instructions)
            let response = try await session.respond(to: DictationCleanupPrompt.userPrompt(for: raw))
            return DictationCleanupPrompt.sanitizeOutput(response.content, fallbackRaw: raw)
        } catch {
            return nil
        }
    }

    private static func cleanWithOpenAI(
        raw: String,
        style: DictationCleanupStyle,
        personalVocabulary: [String],
        apiKey: String
    ) async -> String? {
        guard let url = URL(string: "\(DictationSettings.openAIBaseURL)/chat/completions") else {
            return nil
        }

        let payload: [String: Any] = [
            "model": DictationSettings.openAICleanupModel,
            "temperature": 0.1,
            "messages": [
                [
                    "role": "system",
                    "content": DictationCleanupPrompt.systemInstructions(
                        style: style,
                        personalVocabulary: personalVocabulary
                    ),
                ],
                [
                    "role": "user",
                    "content": DictationCleanupPrompt.userPrompt(for: raw),
                ],
            ],
        ]

        do {
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.timeoutInterval = 25
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: payload)

            let (data, response) = try await URLSession.shared.data(for: request)
            try CloudASREngines.validateHTTP(response: response, data: data)
            guard let content = CloudASREngines.extractChatCompletionText(from: data) else {
                return nil
            }
            return DictationCleanupPrompt.sanitizeOutput(content, fallbackRaw: raw)
        } catch {
            return nil
        }
    }
}
