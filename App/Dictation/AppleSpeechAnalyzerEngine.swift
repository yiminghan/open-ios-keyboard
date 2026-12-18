import AVFoundation
import Foundation
import Speech

enum AppleSpeechEngineError: LocalizedError {
    case unsupportedLocale(String)
    case missingAudioFormat
    case conversionFailed

    var errorDescription: String? {
        switch self {
        case .unsupportedLocale(let id):
            "Apple SpeechAnalyzer does not support locale \(id) on this device."
        case .missingAudioFormat:
            "Could not negotiate an audio format with Apple SpeechAnalyzer."
        case .conversionFailed:
            "Failed to convert microphone audio for SpeechAnalyzer."
        }
    }
}

/// Real-time on-device iOS 26+ `SpeechAnalyzer` + `SpeechTranscriber` streaming engine.
final class AppleSpeechAnalyzerSession: @unchecked Sendable {
    private var analyzer: SpeechAnalyzer?
    private var transcriber: SpeechTranscriber?
    private var continuation: AsyncStream<AnalyzerInput>.Continuation?
    private var resultsTask: Task<Void, Never>?
    private var targetFormat: AVAudioFormat?
    private var converter: AVAudioConverter?

    private let lock = NSLock()
    private var committedText = ""
    private var volatileText = ""
    private var isStopped = false

    func start(
        localeIdentifier: String,
        onPartial: @escaping @Sendable (String) -> Void
    ) async throws {
        let requestedLocale = Locale(identifier: localeIdentifier)
        let locale: Locale
        if let supported = await SpeechTranscriber.supportedLocale(equivalentTo: requestedLocale) {
            locale = supported
        } else if let fallback = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: "en-US")) {
            locale = fallback
        } else {
            throw AppleSpeechEngineError.unsupportedLocale(localeIdentifier)
        }

        let transcriber = SpeechTranscriber(
            locale: locale,
            transcriptionOptions: [],
            reportingOptions: [.volatileResults],
            attributeOptions: []
        )
        self.transcriber = transcriber

        if let installationRequest = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await installationRequest.downloadAndInstall()
        }

        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw AppleSpeechEngineError.missingAudioFormat
        }
        self.targetFormat = format

        let analyzer = SpeechAnalyzer(modules: [transcriber])
        self.analyzer = analyzer
        try await analyzer.prepareToAnalyze(in: format)

        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream()
        self.continuation = continuation

        resultsTask = Task { [weak self] in
            do {
                for try await result in transcriber.results {
                    guard let self else { break }
                    let piece = String(result.text.characters)
                    let combined = self.updateText(piece: piece, isFinal: result.isFinal)
                    onPartial(combined)
                }
            } catch {
                // Cancellation or finish ends the result stream cleanly.
            }
        }

        try await analyzer.start(inputSequence: stream)
    }

    func append(buffer: AVAudioPCMBuffer) {
        let state = lock.withLock { () -> (Bool, AVAudioFormat?, AsyncStream<AnalyzerInput>.Continuation?) in
            (isStopped, targetFormat, continuation)
        }
        guard !state.0, let targetFormat = state.1, let continuation = state.2 else { return }

        let convertedBuffer: AVAudioPCMBuffer
        if buffer.format == targetFormat {
            convertedBuffer = buffer
        } else {
            guard let converted = convert(buffer: buffer, to: targetFormat) else { return }
            convertedBuffer = converted
        }
        continuation.yield(AnalyzerInput(buffer: convertedBuffer))
    }

    func finish() async -> String {
        let cont = lock.withLock { () -> AsyncStream<AnalyzerInput>.Continuation? in
            isStopped = true
            let c = continuation
            continuation = nil
            return c
        }

        cont?.finish()
        if let analyzer {
            try? await analyzer.finalizeAndFinishThroughEndOfInput()
        }
        if let resultsTask {
            await resultsTask.value
        }
        self.analyzer = nil
        self.transcriber = nil
        self.resultsTask = nil
        self.converter = nil

        return lock.withLock {
            combineText(committed: committedText, volatile: volatileText)
        }
    }

    func cancel() async {
        let cont = lock.withLock { () -> AsyncStream<AnalyzerInput>.Continuation? in
            isStopped = true
            let c = continuation
            continuation = nil
            return c
        }

        cont?.finish()
        if let analyzer {
            await analyzer.cancelAndFinishNow()
        }
        resultsTask?.cancel()
        self.analyzer = nil
        self.transcriber = nil
        self.resultsTask = nil
        self.converter = nil
    }

    private func updateText(piece: String, isFinal: Bool) -> String {
        lock.lock()
        defer { lock.unlock() }
        if isFinal {
            committedText = combineText(committed: committedText, volatile: piece)
            volatileText = ""
        } else {
            volatileText = piece
        }
        return combineText(committed: committedText, volatile: volatileText)
    }

    private func combineText(committed: String, volatile: String) -> String {
        let c = committed.trimmingCharacters(in: .whitespacesAndNewlines)
        let v = volatile.trimmingCharacters(in: .whitespacesAndNewlines)
        if c.isEmpty { return v }
        if v.isEmpty { return c }
        let needsSpace = !(c.last?.isWhitespace ?? true)
            && !(c.unicodeScalars.last.map(Self.isCJK) ?? false)
            && !(v.unicodeScalars.first.map(Self.isCJK) ?? false)
        return needsSpace ? "\(c) \(v)" : "\(c)\(v)"
    }

    private static func isCJK(_ scalar: Unicode.Scalar) -> Bool {
        let v = scalar.value
        return (0x4E00...0x9FFF).contains(v) || (0x3400...0x4DBF).contains(v) || (0x3000...0x303F).contains(v)
    }

    private func convert(buffer: AVAudioPCMBuffer, to targetFormat: AVAudioFormat) -> AVAudioPCMBuffer? {
        if converter == nil || converter?.inputFormat != buffer.format || converter?.outputFormat != targetFormat {
            converter = AVAudioConverter(from: buffer.format, to: targetFormat)
        }
        guard let converter else { return nil }
        let ratio = targetFormat.sampleRate / buffer.format.sampleRate
        let outFrames = AVAudioFrameCount(ceil(Double(buffer.frameLength) * ratio)) + 16
        guard let output = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: max(outFrames, 1)) else {
            return nil
        }

        final class InputBox: @unchecked Sendable {
            var consumed = false
            let buffer: AVAudioPCMBuffer
            init(_ buffer: AVAudioPCMBuffer) { self.buffer = buffer }
        }
        let box = InputBox(buffer)
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, outStatus in
            if box.consumed {
                outStatus.pointee = .noDataNow
                return nil
            }
            box.consumed = true
            outStatus.pointee = .haveData
            return box.buffer
        }
        guard error == nil, status != .error, output.frameLength > 0 else { return nil }
        return output
    }
}
