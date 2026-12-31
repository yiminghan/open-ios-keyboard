import KeyboardCore
import SwiftUI

struct DictationSettingsView: View {
    private static let sharedDefaults = KeyboardSettings.sharedDefaults()

    @State private var settings = DictationSettings.load(from: sharedDefaults)
    @State private var openAIKey = DictationKeychain.loadKeychainOnly(.openAIAPIKey)

    private var coordinator: DictationCoordinator { .shared }

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $settings.isEnabled) {
                    Label("Voice Dictation", systemImage: "mic.fill")
                }
            }

            if settings.isEnabled {
                trySection
                preferencesSection
                if settings.engine == .cloud {
                    apiKeySection
                }
                if coordinator.isBackgroundSessionWarm {
                    Section {
                        Button("End Active Mic Session", role: .destructive) {
                            coordinator.endWarmBackgroundSession()
                        }
                    }
                }
            }
        }
        .navigationTitle("Voice Dictation")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            settings = DictationSettings.load(from: Self.sharedDefaults)
        }
        .onChange(of: settings) {
            settings.save(to: Self.sharedDefaults)
            DictationIPC.postDarwinNotification(KeyboardSettings.didChangeNotificationName)
        }
        .onChange(of: openAIKey) {
            DictationKeychain.save(openAIKey, for: .openAIAPIKey)
            QuickActionKeychain.openAIKey = DictationKeychain.load(.openAIAPIKey)
        }
    }

    private var trySection: some View {
        Section("Try Dictation") {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Button {
                        Task {
                            if coordinator.phase == .listening {
                                await coordinator.stopAndTranscribe()
                            } else {
                                await coordinator.startDictation(keyboardLanguageID: nil)
                            }
                        }
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: coordinator.phase == .listening ? "stop.circle.fill" : "mic.fill")
                            Text(recordButtonTitle)
                                .fontWeight(.semibold)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(coordinator.phase == .listening ? .red : .accentColor)
                    .disabled(coordinator.phase == .transcribing || coordinator.phase == .cleaningUp)

                    if coordinator.phase == .listening {
                        Button("Cancel") {
                            Task { await coordinator.cancelDictation() }
                        }
                        .buttonStyle(.bordered)
                    }
                }

                if coordinator.phase == .listening {
                    DictationWaveformView(level: coordinator.audioLevel)
                        .frame(height: 24)
                    if !coordinator.partialTranscript.isEmpty {
                        Text(coordinator.partialTranscript)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                } else if coordinator.phase == .transcribing || coordinator.phase == .cleaningUp {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text(coordinator.phase == .transcribing ? "Transcribing…" : "Polishing…")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }

                if let error = coordinator.errorMessage, !error.isEmpty {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(.red)
                }

                if !coordinator.finalTranscript.isEmpty {
                    Text(coordinator.finalTranscript)
                        .font(.body)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                        .background(.fill.tertiary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }
            .padding(.vertical, 4)
        }
    }

    private var preferencesSection: some View {
        Section {
            Picker("Processing", selection: $settings.engine) {
                ForEach(DictationEngineKind.allCases) { engine in
                    Text(engine.displayName).tag(engine)
                }
            }

            Picker("Language", selection: $settings.languageMode) {
                ForEach(DictationLanguageMode.allCases) { mode in
                    Text(mode.displayName).tag(mode)
                }
            }

            Toggle("Smart Polish", isOn: $settings.smartCleanup)

            if settings.smartCleanup {
                Picker("Style", selection: $settings.cleanupStyle) {
                    ForEach(DictationCleanupStyle.allCases) { style in
                        Text(style.displayName).tag(style)
                    }
                }
            }
        }
    }

    private var apiKeySection: some View {
        Section("OpenAI API Key") {
            SecureField(
                DictationKeychain.hasLocalEnvFallback(.openAIAPIKey) && openAIKey.isEmpty
                    ? "Using local key (tap to override)"
                    : "sk-…",
                text: $openAIKey
            )
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()

            if DictationKeychain.hasLocalEnvFallback(.openAIAPIKey) && openAIKey.isEmpty {
                Label("Connected via local .env", systemImage: "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.green)
            }
        }
    }

    private var recordButtonTitle: String {
        switch coordinator.phase {
        case .listening: "Stop"
        case .transcribing: "Transcribing…"
        case .cleaningUp: "Polishing…"
        default: "Dictate"
        }
    }
}

struct DictationWaveformView: View {
    let level: Float

    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<18, id: \.self) { index in
                let centerDistance = abs(Double(index) - 8.5) / 8.5
                let envelope = max(0.18, 1.0 - centerDistance * 0.72)
                let jitter = 0.75 + 0.25 * sin(Double(index) * 1.4 + Double(level) * 12)
                let heightFraction = max(0.16, min(1.0, Double(level) * envelope * jitter + 0.14))
                Capsule()
                    .fill(Color.red.gradient)
                    .frame(maxWidth: .infinity)
                    .scaleEffect(y: heightFraction, anchor: .center)
                    .animation(.easeOut(duration: 0.08), value: level)
            }
        }
    }
}
