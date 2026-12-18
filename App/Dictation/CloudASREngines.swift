import Foundation
import KeyboardCore

enum CloudASRError: LocalizedError {
    case missingAPIKey
    case invalidEndpoint(String)
    case httpError(Int, String)
    case emptyResponse

    var errorDescription: String? {
        switch self {
        case .missingAPIKey:
            "Add your OpenAI API key in Voice Dictation settings (or local .env)."
        case .invalidEndpoint(let url):
            "Invalid API endpoint URL: \(url)"
        case .httpError(let code, let body):
            "Cloud transcription failed (\(code)): \(body.prefix(160))"
        case .emptyResponse:
            "No speech detected."
        }
    }
}

enum CloudASREngines {
    // TODO: Re-add DashScope (Qwen3-ASR Flash) / alternative cloud providers when needed.

    static func transcribeOpenAI(
        samples: [Float],
        apiKey: String,
        languageHint: String?,
        personalVocabulary: [String]
    ) async throws -> String {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            throw CloudASRError.missingAPIKey
        }

        let base = DictationSettings.openAIBaseURL
        guard let url = URL(string: "\(base)/audio/transcriptions") else {
            throw CloudASRError.invalidEndpoint(base)
        }

        let wavData = DictationAudioEncoding.encodeWAV(samples: samples, sampleRate: 16_000)
        let boundary = "OpenKeyboard-\(UUID().uuidString)"

        var body = Data()
        func appendField(name: String, value: String) {
            body.append(Data("--\(boundary)\r\n".utf8))
            body.append(Data("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n".utf8))
            body.append(Data("\(value)\r\n".utf8))
        }

        appendField(name: "model", value: DictationSettings.openAITranscriptionModel)
        appendField(name: "response_format", value: "json")
        if let languageHint, !languageHint.isEmpty {
            appendField(name: "language", value: languageHint)
        }
        let vocab = personalVocabulary
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if !vocab.isEmpty {
            appendField(name: "prompt", value: Array(vocab.prefix(60)).joined(separator: ", "))
        }

        body.append(Data("--\(boundary)\r\n".utf8))
        body.append(Data("Content-Disposition: form-data; name=\"file\"; filename=\"dictation.wav\"\r\n".utf8))
        body.append(Data("Content-Type: audio/wav\r\n\r\n".utf8))
        body.append(wavData)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 45
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = body

        let (data, response) = try await URLSession.shared.data(for: request)
        try validateHTTP(response: response, data: data)

        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let text = json["text"] as? String else {
            throw CloudASRError.emptyResponse
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func validateHTTP(response: URLResponse, data: Data) throws {
        guard let http = response as? HTTPURLResponse else {
            throw CloudASRError.httpError(-1, "No HTTP response")
        }
        guard (200...299).contains(http.statusCode) else {
            let message = String(data: data, encoding: .utf8) ?? "Unknown error"
            throw CloudASRError.httpError(http.statusCode, message)
        }
    }

    static func extractChatCompletionText(from data: Data) -> String? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = json["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any] else {
            return nil
        }
        if let content = message["content"] as? String {
            return content
        }
        if let parts = message["content"] as? [[String: Any]] {
            let combined = parts.compactMap { $0["text"] as? String }.joined()
            return combined.isEmpty ? nil : combined
        }
        return nil
    }
}
