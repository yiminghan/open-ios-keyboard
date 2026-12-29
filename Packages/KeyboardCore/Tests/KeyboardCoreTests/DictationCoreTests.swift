import Foundation
import Testing
@testable import KeyboardCore

@Test func dictationSettingsRoundTripPersistence() throws {
    let suite = "org.openkeyboard.tests.dictation.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }

    let custom = DictationSettings(
        isEnabled: true,
        engine: .onDevice,
        languageMode: .followKeyboard,
        smartCleanup: false,
        cleanupStyle: .concise
    )
    custom.save(to: defaults)

    let loaded = DictationSettings.load(from: defaults)
    #expect(loaded == custom)
    #expect(loaded.languageMode.resolvedLanguageHint(keyboardLanguageID: "zh-Hans") == "zh")
    #expect(loaded.languageMode.resolvedLocaleIdentifier(keyboardLanguageID: "en") == "en-US")
}

@Test func dictationDeepLinkRoundTrip() throws {
    let url = try #require(DictationDeepLink.url(languageID: "zh-Hans"))
    let parsed = DictationDeepLink.parse(url)
    #expect(parsed.isDictation)
    #expect(parsed.languageID == "zh-Hans")

    let other = try #require(URL(string: "https://example.com"))
    #expect(!DictationDeepLink.parse(other).isDictation)
}

@Test func dictationIPCPersistsStateAndConsumption() throws {
    let suite = "org.openkeyboard.tests.dictation.ipc.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }

    let state = DictationIPCState(
        phase: .ready,
        sessionID: "s1",
        rawTranscript: "um hello 世界",
        finalTranscript: "Hello 世界",
        transcriptID: "t-123",
        engineLabel: "Qwen3 Local",
        cleanupLabel: "AI Cleanup",
        asrDurationMs: 420,
        cleanupDurationMs: 180,
        updatedAt: 1000,
        sessionWarmUntil: 5000
    )
    DictationIPC.saveState(state, to: defaults, notify: false)

    let loaded = DictationIPC.loadState(from: defaults)
    #expect(loaded == state)
    #expect(loaded.isBackgroundSessionWarm(at: 4000))
    #expect(!loaded.isBackgroundSessionWarm(at: 5001))

    DictationIPC.markTranscriptConsumed("t-123", in: defaults)
    #expect(DictationIPC.lastConsumedTranscriptID(from: defaults) == "t-123")
}

@Test func dictationWAVEncodingProducesValidHeaderAndPayload() {
    let samples: [Float] = [0.0, 0.5, -0.5, 1.0, -1.0]
    let wav = DictationAudioEncoding.encodeWAV(samples: samples, sampleRate: 16_000)

    #expect(wav.count == 44 + samples.count * 2)
    #expect(String(data: wav[0..<4], encoding: .ascii) == "RIFF")
    #expect(String(data: wav[8..<12], encoding: .ascii) == "WAVE")
    #expect(String(data: wav[12..<16], encoding: .ascii) == "fmt ")
    #expect(String(data: wav[36..<40], encoding: .ascii) == "data")
}

@Test func dictationCleanupSanitizationHandlesThinkTagsQuotesAndHallucinations() {
    let raw = "um 明天三点 不对 四点 review PR"
    #expect(
        DictationCleanupPrompt.sanitizeOutput("<think>reasoning</think>\n\"明天四点 review PR\"", fallbackRaw: raw)
            == "明天四点 review PR"
    )
    #expect(
        DictationCleanupPrompt.sanitizeOutput("   ", fallbackRaw: raw) == raw
    )
    let runaway = String(repeating: "very long hallucination ", count: 40)
    #expect(
        DictationCleanupPrompt.sanitizeOutput(runaway, fallbackRaw: raw) == raw
    )
}

@Test func abandonedListeningStateExpires() {
    let state = DictationIPCState(
        phase: .listening,
        partialTranscript: "hello",
        updatedAt: 1000,
        sessionWarmUntil: 1900,
        isHostAppActive: true
    )
    #expect(state.expiringAbandonedSession(at: 1005) == state)

    let expired = state.expiringAbandonedSession(at: 1011)
    #expect(expired.phase == .idle)
    #expect(expired.partialTranscript.isEmpty)
    #expect(!expired.isReadyForInPlaceDictation(at: 1011))
}

@Test func processingStateToleratesSlowNetworkBeforeExpiring() {
    let state = DictationIPCState(phase: .transcribing, updatedAt: 1000)
    #expect(state.expiringAbandonedSession(at: 1060) == state)
    #expect(state.expiringAbandonedSession(at: 1121).phase == .idle)
}

@Test func finishedStatesKeepTheirWarmSession() {
    let state = DictationIPCState(phase: .ready, updatedAt: 1000, sessionWarmUntil: 1900)
    #expect(state.expiringAbandonedSession(at: 1500) == state)
}
