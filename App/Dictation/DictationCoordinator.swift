import AVFoundation
import Foundation
import KeyboardCore
import Observation
import Speech
import UIKit

@Observable
@MainActor
final class DictationCoordinator {
    static let shared = DictationCoordinator()

    var phase: DictationPhase = .idle
    var partialTranscript = ""
    var rawTranscript = ""
    var finalTranscript = ""
    var audioLevel: Float = 0
    var errorMessage: String?
    var isDeepLinkOverlayPresented = false
    var isBackgroundSessionWarm = false

    private let sharedDefaults = KeyboardSettings.sharedDefaults()
    private let audioEngine = AVAudioEngine()
    private var silentKeepAliveNode: AVAudioSourceNode?
    private var isAudioSessionActive = false
    private let sampleStore = AudioSampleBuffer()
    private var appleSpeechSession: AppleSpeechAnalyzerSession?

    private var currentSessionID = ""
    private var currentKeyboardLanguageID: String?
    /// Whether the words are text to type or a Quick Action to run.
    private(set) var purpose: DictationPurpose = .dictation
    private var lastProcessedCommandID: String?
    private var warmTimer: Task<Void, Never>?
    private var levelPublishCounter = 0
    private var isHostAppActive = false

    private static let warmWindowSeconds: TimeInterval = 900

    private init() {
        observeDarwinCommands()
        observeAudioSessionInterruptions()
        Self.cleanupLegacyQwenCache()
    }

    /// Reclaims disk space if the earlier experimental local Qwen3-ASR cache exists on device.
    private nonisolated static func cleanupLegacyQwenCache() {
        Task.detached(priority: .background) {
            guard let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
                return
            }
            let legacyDir = appSupport.appendingPathComponent("Qwen3ASRCoreML", isDirectory: true)
            if FileManager.default.fileExists(atPath: legacyDir.path) {
                try? FileManager.default.removeItem(at: legacyDir)
            }
        }
    }

    func currentSettings() -> DictationSettings {
        DictationSettings.load(from: sharedDefaults)
    }

    func setHostAppActive(_ active: Bool) {
        isHostAppActive = active
        if !active {
            // User swiped back to their host app — dismiss the brief handoff card while keeping mic live.
            isDeepLinkOverlayPresented = false
        }
        if isListeningWithoutAudio {
            Task { await cancelDictation() }
        } else {
            publishIPCState()
        }
    }

    /// iOS can stop the engine (route change, suspension) without an interruption notification,
    /// which leaves `phase` claiming to listen while nothing is captured.
    private var isListeningWithoutAudio: Bool {
        phase == .listening && !audioEngine.isRunning
    }

    func handleDeepLink(_ url: URL) {
        let parsed = DictationDeepLink.parse(url)
        guard parsed.isDictation else { return }
        isDeepLinkOverlayPresented = true
        Task {
            await startDictation(keyboardLanguageID: parsed.languageID, purpose: parsed.purpose)
        }
    }

    func dismissDeepLinkOverlay() {
        isDeepLinkOverlayPresented = false
    }

    // MARK: - Dictation Lifecycle

    func startDictation(keyboardLanguageID: String? = nil, purpose: DictationPurpose = .dictation) async {
        if isListeningWithoutAudio {
            await cancelDictation()
        }
        if phase == .listening || phase == .transcribing || phase == .cleaningUp {
            return
        }

        let settings = currentSettings()
        currentSessionID = UUID().uuidString
        currentKeyboardLanguageID = keyboardLanguageID
        self.purpose = purpose
        partialTranscript = ""
        rawTranscript = ""
        finalTranscript = ""
        errorMessage = nil
        audioLevel = 0

        guard await Self.requestMicrophonePermission() else {
            fail(with: "Microphone permission is required. Enable it in iOS Settings → OpenKeyboard.")
            return
        }

        if settings.engine == .onDevice {
            let speechAuthorized = await Self.requestSpeechRecognitionPermission()
            guard speechAuthorized else {
                fail(with: "Speech Recognition permission is required for on-device dictation.")
                return
            }
        }

        do {
            try configureAudioSession()
            sampleStore.reset()

            if settings.engine == .onDevice {
                let localeID = settings.languageMode.resolvedLocaleIdentifier(keyboardLanguageID: keyboardLanguageID)
                let session = AppleSpeechAnalyzerSession()
                try await session.start(localeIdentifier: localeID) { [weak self] liveText in
                    Task { @MainActor [weak self] in
                        guard let self, self.phase == .listening else { return }
                        self.partialTranscript = liveText
                        self.publishIPCState()
                    }
                }
                self.appleSpeechSession = session
            } else {
                self.appleSpeechSession = nil
            }

            try startAudioCapture()
            phase = .listening
            isBackgroundSessionWarm = true
            publishIPCState()
        } catch {
            stopAudioCapture(keepSessionWarm: false)
            let nsError = error as NSError
            if nsError.code == AVAudioSession.ErrorCode.cannotInterruptOthers.rawValue {
                fail(with: "Mic session paused in background — tap mic again to reconnect.")
            } else {
                fail(with: error.localizedDescription)
            }
        }
    }

    func stopAndTranscribe() async {
        guard phase == .listening else { return }

        let settings = currentSettings()
        stopAudioCapture(keepSessionWarm: true)

        phase = .transcribing
        audioLevel = 0
        publishIPCState()

        let samples = sampleStore.snapshot()
        let sessionID = currentSessionID
        /// Cancelling, or starting over, while the words were being worked out.
        func wasCancelled() -> Bool {
            sessionID != currentSessionID || (phase != .transcribing && phase != .cleaningUp)
        }

        do {
            let raw: String
            switch settings.engine {
            case .onDevice:
                if let session = appleSpeechSession {
                    raw = await session.finish()
                    appleSpeechSession = nil
                } else {
                    raw = partialTranscript
                }

            case .cloud:
                let hint = settings.languageMode.resolvedLanguageHint(keyboardLanguageID: currentKeyboardLanguageID)
                let key = DictationKeychain.load(.openAIAPIKey)
                let vocab = loadPersonalVocabulary()
                raw = try await CloudASREngines.transcribeOpenAI(
                    samples: samples,
                    apiKey: key,
                    languageHint: hint,
                    personalVocabulary: vocab
                )
            }

            guard !wasCancelled() else { return }

            let trimmedRaw = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedRaw.isEmpty else {
                phase = .idle
                errorMessage = "No speech detected."
                publishIPCState()
                return
            }

            rawTranscript = trimmedRaw
            finalTranscript = trimmedRaw

            // Polishing rewrites text for reading, which could change what an action is asked to do.
            if settings.smartCleanup, purpose == .dictation {
                phase = .cleaningUp
                publishIPCState()

                let vocab = loadPersonalVocabulary()
                let openAIKey = DictationKeychain.load(.openAIAPIKey)
                let cleanupResult = await DictationCleanupEngine.clean(
                    rawTranscript: trimmedRaw,
                    settings: settings,
                    personalVocabulary: vocab,
                    openAIAPIKey: openAIKey
                )
                guard !wasCancelled() else { return }
                finalTranscript = cleanupResult.text
            }

            phase = .ready
            publishIPCState(newTranscriptID: UUID().uuidString)
            scheduleWarmSessionExpiry()
        } catch {
            guard !wasCancelled() else { return }
            fail(with: error.localizedDescription)
        }
    }

    func cancelDictation() async {
        if let session = appleSpeechSession {
            await session.cancel()
            appleSpeechSession = nil
        }
        stopAudioCapture(keepSessionWarm: true)
        phase = .idle
        partialTranscript = ""
        audioLevel = 0
        errorMessage = nil
        publishIPCState()
    }

    func endWarmBackgroundSession() {
        warmTimer?.cancel()
        warmTimer = nil
        stopAudioCapture(keepSessionWarm: false)
        isBackgroundSessionWarm = false
        publishIPCState()
    }

    // MARK: - Audio Engine

    private func configureAudioSession() throws {
        // When the warm background session is already active and running, do NOT call
        // setCategory/setActive(true) again — iOS rejects setActive(true) from the background
        // with OSStatus 560557684 ('!int' / AVAudioSessionErrorCodeCannotInterruptOthers).
        if isAudioSessionActive && audioEngine.isRunning {
            return
        }

        let session = AVAudioSession.sharedInstance()
        try session.setCategory(
            .playAndRecord,
            mode: .default,
            options: [.mixWithOthers, .defaultToSpeaker, .allowBluetoothHFP]
        )
        try session.setActive(true)
        isAudioSessionActive = true
    }

    private func observeAudioSessionInterruptions() {
        NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let typeRaw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let type = typeRaw.flatMap(AVAudioSession.InterruptionType.init(rawValue:))
            Task { @MainActor [weak self] in
                guard let self, type == .began else { return }
                self.isAudioSessionActive = false
                self.isBackgroundSessionWarm = false
                if self.phase == .listening {
                    await self.cancelDictation()
                } else {
                    self.stopAudioCapture(keepSessionWarm: false)
                    self.publishIPCState()
                }
            }
        }

        NotificationCenter.default.addObserver(
            forName: AVAudioSession.mediaServicesWereResetNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isAudioSessionActive = false
                self.isBackgroundSessionWarm = false
                self.silentKeepAliveNode = nil
                self.audioEngine.reset()
                self.publishIPCState()
            }
        }
    }

    private func startAudioCapture() throws {
        let inputNode = audioEngine.inputNode
        inputNode.removeTap(onBus: 0)

        if silentKeepAliveNode == nil {
            let sourceNode = Self.makeSilentKeepAliveNode()
            audioEngine.attach(sourceNode)
            audioEngine.connect(sourceNode, to: audioEngine.mainMixerNode, format: nil)
            audioEngine.mainMixerNode.outputVolume = 0
            silentKeepAliveNode = sourceNode
        }

        let hwFormat = inputNode.outputFormat(forBus: 0)
        guard let target16k = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: 16_000,
            channels: 1,
            interleaved: false
        ) else {
            throw AppleSpeechEngineError.missingAudioFormat
        }
        let resampler = AVAudioConverter(from: hwFormat, to: target16k)
        let speechSession = self.appleSpeechSession
        let store = self.sampleStore

        Self.installAudioTap(
            on: inputNode,
            format: hwFormat,
            resampler: resampler,
            targetFormat: target16k,
            speechSession: speechSession,
            store: store
        ) { [weak self] normalizedLevel in
            Task { @MainActor [weak self] in
                guard let self, self.phase == .listening else { return }
                self.audioLevel = self.audioLevel * 0.65 + normalizedLevel * 0.35
                self.levelPublishCounter += 1
                if self.levelPublishCounter >= 6 {
                    self.levelPublishCounter = 0
                    self.publishIPCState()
                }
            }
        }

        if !audioEngine.isRunning {
            audioEngine.prepare()
            try audioEngine.start()
        }
    }

    private nonisolated static func makeSilentKeepAliveNode() -> AVAudioSourceNode {
        AVAudioSourceNode { _, _, _, audioBufferList -> OSStatus in
            let abl = UnsafeMutableAudioBufferListPointer(audioBufferList)
            for buf in abl {
                if let data = buf.mData {
                    memset(data, 0, Int(buf.mDataByteSize))
                }
            }
            return noErr
        }
    }

    private nonisolated static func installAudioTap(
        on inputNode: AVAudioInputNode,
        format: AVAudioFormat,
        resampler: AVAudioConverter?,
        targetFormat: AVAudioFormat,
        speechSession: AppleSpeechAnalyzerSession?,
        store: AudioSampleBuffer,
        onLevel: @escaping @Sendable (Float) -> Void
    ) {
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            speechSession?.append(buffer: buffer)

            let samples16k = Self.resampleTo16kMono(buffer: buffer, converter: resampler, targetFormat: targetFormat)
            if !samples16k.isEmpty {
                store.append(samples16k)
            }

            let rms = Self.computeRMS(buffer: buffer)
            let normalized = min(1.0, max(0.0, (rms - 0.008) * 7.5))
            onLevel(normalized)
        }
    }

    private func stopAudioCapture(keepSessionWarm: Bool) {
        audioEngine.inputNode.removeTap(onBus: 0)
        if keepSessionWarm {
            if !audioEngine.isRunning {
                audioEngine.prepare()
                try? audioEngine.start()
            }
            isBackgroundSessionWarm = true
            scheduleWarmSessionExpiry()
        } else {
            warmTimer?.cancel()
            warmTimer = nil
            if audioEngine.isRunning {
                audioEngine.stop()
            }
            isAudioSessionActive = false
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            isBackgroundSessionWarm = false
        }
    }

    private func scheduleWarmSessionExpiry() {
        warmTimer?.cancel()
        warmTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.warmWindowSeconds))
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard let self, self.phase != .listening, self.phase != .transcribing, self.phase != .cleaningUp else {
                    return
                }
                self.stopAudioCapture(keepSessionWarm: false)
                self.publishIPCState()
            }
        }
    }

    private nonisolated static func computeRMS(buffer: AVAudioPCMBuffer) -> Float {
        guard let channel = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return 0 }
        let count = Int(buffer.frameLength)
        var sum: Float = 0
        for i in 0..<count {
            let v = channel[i]
            sum += v * v
        }
        return sqrt(sum / Float(count))
    }

    private nonisolated static func resampleTo16kMono(
        buffer: AVAudioPCMBuffer,
        converter: AVAudioConverter?,
        targetFormat: AVAudioFormat
    ) -> [Float] {
        guard let converter else { return [] }
        let ratio = targetFormat.sampleRate / buffer.format.sampleRate
        let outFrames = AVAudioFrameCount(ceil(Double(buffer.frameLength) * ratio)) + 16
        guard let output = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: max(outFrames, 1)) else {
            return []
        }
        final class Box: @unchecked Sendable {
            var used = false
            let buf: AVAudioPCMBuffer
            init(_ b: AVAudioPCMBuffer) { self.buf = b }
        }
        let box = Box(buffer)
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, outStatus in
            if box.used {
                outStatus.pointee = .noDataNow
                return nil
            }
            box.used = true
            outStatus.pointee = .haveData
            return box.buf
        }
        guard error == nil, status != .error, output.frameLength > 0, let ptr = output.floatChannelData?[0] else {
            return []
        }
        return Array(UnsafeBufferPointer(start: ptr, count: Int(output.frameLength)))
    }

    // MARK: - Permissions & Helpers

    private nonisolated static func requestMicrophonePermission() async -> Bool {
        await AVAudioApplication.requestRecordPermission()
    }

    private nonisolated static func requestSpeechRecognitionPermission() async -> Bool {
        let status = SFSpeechRecognizer.authorizationStatus()
        if status == .authorized { return true }
        return await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { newStatus in
                continuation.resume(returning: newStatus == .authorized)
            }
        }
    }

    private func loadPersonalVocabulary() -> [String] {
        let store = EnglishUserWordsStore(sharedDefaults: sharedDefaults, localDefaults: .standard)
        return store.allWords.sorted()
    }

    private func fail(with message: String) {
        phase = .error
        errorMessage = message
        audioLevel = 0
        publishIPCState()
    }

    // MARK: - Darwin IPC

    private func publishIPCState(newTranscriptID: String? = nil) {
        let existing = DictationIPC.loadState(from: sharedDefaults)
        let now = Date().timeIntervalSince1970
        let warmUntil = isBackgroundSessionWarm ? now + Self.warmWindowSeconds : 0
        let state = DictationIPCState(
            phase: phase,
            sessionID: currentSessionID,
            partialTranscript: partialTranscript,
            rawTranscript: rawTranscript,
            finalTranscript: finalTranscript,
            transcriptID: newTranscriptID ?? existing.transcriptID,
            audioLevel: audioLevel,
            engineLabel: "",
            cleanupLabel: "",
            errorMessage: errorMessage,
            updatedAt: now,
            sessionWarmUntil: warmUntil,
            isHostAppActive: isHostAppActive,
            purpose: purpose
        )
        DictationIPC.saveState(state, to: sharedDefaults, notify: true)
    }

    private func observeDarwinCommands() {
        CFNotificationCenterAddObserver(
            CFNotificationCenterGetDarwinNotifyCenter(),
            Unmanaged.passUnretained(self).toOpaque(),
            Self.commandCallback,
            DictationIPC.commandNotificationName as CFString,
            nil,
            .deliverImmediately
        )
    }

    private static let commandCallback: CFNotificationCallback = { _, observer, _, _, _ in
        guard let observer else { return }
        let coordinator = Unmanaged<DictationCoordinator>.fromOpaque(observer).takeUnretainedValue()
        Task { @MainActor [weak coordinator] in
            coordinator?.processIncomingCommand()
        }
    }

    private func processIncomingCommand() {
        guard let command = DictationIPC.loadCommand(from: sharedDefaults),
              command.id != lastProcessedCommandID else {
            return
        }
        guard Date().timeIntervalSince1970 - command.timestamp < 10 else { return }
        lastProcessedCommandID = command.id

        Task {
            switch command.action {
            case .start:
                await startDictation(keyboardLanguageID: command.keyboardLanguageID, purpose: command.purpose)
            case .stop:
                await stopAndTranscribe()
            case .cancel:
                await cancelDictation()
            }
        }
    }
}

private final class AudioSampleBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var samples: [Float] = []

    func reset() {
        lock.lock()
        samples.removeAll(keepingCapacity: true)
        lock.unlock()
    }

    func append(_ chunk: [Float]) {
        lock.lock()
        if samples.count < 16_000 * 120 {
            samples.append(contentsOf: chunk)
        }
        lock.unlock()
    }

    func snapshot() -> [Float] {
        lock.lock()
        let copy = samples
        lock.unlock()
        return copy
    }
}
