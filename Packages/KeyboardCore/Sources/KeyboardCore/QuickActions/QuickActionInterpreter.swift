import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

public enum QuickActionInterpretation: Equatable, Sendable {
    case draft(QuickActionDraft)
    /// Understood, but nothing the user set up fits.
    case noAction
}

/// Asks a model which action a command means, then falls back to simple rules.
public struct QuickActionInterpreter: Sendable {
    public var prefersCloud: Bool
    public var openAIKey: String

    public init(prefersCloud: Bool, openAIKey: String) {
        self.prefersCloud = prefersCloud
        self.openAIKey = openAIKey
    }

    public func interpret(_ heard: String, context: QuickActionContext) async throws -> QuickActionInterpretation {
        guard !context.candidateActions.isEmpty else { return .noAction }
        var understoodNothing = false

        if prefersCloud, !openAIKey.isEmpty, let reply = await askOpenAI(heard, context: context) {
            switch reply {
            case .call(let call):
                if let draft = context.draft(from: call, heard: heard) { return .draft(draft) }
            case .noAction:
                understoodNothing = true
            }
        }
        try Task.checkCancellation()

        #if canImport(FoundationModels)
        if !understoodNothing, #available(iOS 26.0, macOS 26.0, *) {
            switch await QuickActionOnDeviceModel.ask(heard, context: context) {
            case .call(let call)?:
                if let draft = context.draft(from: call, heard: heard) { return .draft(draft) }
            case .noAction?:
                understoodNothing = true
            case nil:
                break
            }
        }
        #endif
        try Task.checkCancellation()

        if let draft = QuickActionRules.interpret(heard, context: context) { return .draft(draft) }
        if let id = context.selectedActionID, let action = context.actions.first(where: { $0.id == id }) {
            return .draft(context.manualDraft(for: action, heard: heard))
        }
        return .noAction
    }

    private func askOpenAI(_ heard: String, context: QuickActionContext) async -> QuickActionOpenAI.Reply? {
        guard let url = URL(string: "\(DictationSettings.openAIBaseURL)/chat/completions"),
              let body = try? QuickActionOpenAI.requestBody(heard: heard, context: context) else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 12
        request.setValue("Bearer \(openAIKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return QuickActionOpenAI.reply(from: data)
    }
}

#if canImport(FoundationModels)
@available(iOS 26.0, macOS 26.0, *)
enum QuickActionOnDeviceModel {
    static let noneName = "none"

    static func ask(_ heard: String, context: QuickActionContext) async -> QuickActionOpenAI.Reply? {
        guard case .available = SystemLanguageModel.default.availability else { return nil }
        let functions = context.functions
        do {
            let isForced = context.selectedActionID != nil
            let session = LanguageModelSession(
                instructions: QuickActionPrompt.instructions(for: functions, isForced: isForced)
                    + "\n\nActions:\n" + functions.map { "- \($0.name): \($0.description)" }.joined(separator: "\n")
            )
            let response = try await session.respond(
                to: QuickActionPrompt.user(heard),
                schema: schema(for: functions, isForced: isForced),
                options: GenerationOptions(samplingMode: .greedy)
            )
            let values = QuickActionCall.arguments(fromJSON: response.content.jsonString) ?? [:]
            guard let name = values["action"] else { return nil }
            if name == noneName { return .noAction }
            return .call(QuickActionCall(function: name, arguments: values))
        } catch {
            return nil
        }
    }

    private static func schema(for functions: [QuickActionFunction], isForced: Bool) throws -> GenerationSchema {
        var choices = functions.map { function in
            DynamicGenerationSchema(
                name: function.name,
                description: function.description,
                properties: [
                    .init(name: "action", schema: DynamicGenerationSchema(name: "\(function.name)_id", anyOf: [function.name])),
                ] + function.parameters.map { parameter in
                    let schema = parameter.choices.map {
                        DynamicGenerationSchema(name: "\(function.name)_\(parameter.name)", anyOf: $0)
                    } ?? DynamicGenerationSchema(type: String.self)
                    return .init(
                        name: parameter.name,
                        description: parameter.description,
                        schema: schema,
                        isOptional: !parameter.isRequired
                    )
                }
            )
        }
        if !isForced {
            choices.append(DynamicGenerationSchema(
                name: noneName,
                description: "No action fits",
                properties: [
                    .init(name: "action", schema: DynamicGenerationSchema(name: "none_id", anyOf: [noneName])),
                ]
            ))
        }
        return try GenerationSchema(root: DynamicGenerationSchema(name: "choice", anyOf: choices), dependencies: [])
    }
}
#endif
