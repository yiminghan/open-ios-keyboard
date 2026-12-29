import KeyboardCore
import SwiftUI

/// Minimal handoff card shown only on cold start when iOS requires waking `OpenKeyboard` to acquire the mic.
/// Auto-dismisses as soon as the user swipes back to their app; recording continues in the keyboard bar.
struct DictationOverlayView: View {
    private var coordinator: DictationCoordinator { .shared }

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: iconName)
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(iconColor)

                VStack(alignment: .leading, spacing: 2) {
                    Text(titleText)
                        .font(.headline)
                    Text(subtitleText)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 0)
            }

            if coordinator.phase == .listening {
                DictationWaveformView(level: coordinator.audioLevel)
                    .frame(height: 22)
            } else if coordinator.phase == .transcribing || coordinator.phase == .cleaningUp {
                ProgressView()
            }

            if let error = coordinator.errorMessage, !error.isEmpty {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            HStack(spacing: 10) {
                if coordinator.phase == .listening {
                    Button("Cancel", role: .cancel) {
                        Task {
                            await coordinator.cancelDictation()
                            coordinator.isDeepLinkOverlayPresented = false
                        }
                    }
                    .buttonStyle(.bordered)
                    .frame(maxWidth: .infinity)
                } else {
                    Button("Close") {
                        coordinator.dismissDeepLinkOverlay()
                    }
                    .buttonStyle(.bordered)
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 18)
    }

    private var iconName: String {
        switch coordinator.phase {
        case .error: "exclamationmark.triangle.fill"
        case .ready: "checkmark.circle.fill"
        default: "mic.circle.fill"
        }
    }

    private var iconColor: Color {
        switch coordinator.phase {
        case .error: .red
        case .ready: .green
        default: .red
        }
    }

    private var titleText: String {
        switch coordinator.phase {
        case .listening: "Mic Ready — Return to Your App"
        case .transcribing: "Transcribing…"
        case .cleaningUp: "Polishing…"
        case .ready: coordinator.purpose == .action ? "Action Ready" : "Text Ready"
        case .error: "Microphone Unavailable"
        case .idle: "Connecting Microphone…"
        }
    }

    private var subtitleText: String {
        switch coordinator.phase {
        case .listening:
            "Swipe back and keep speaking in your keyboard. Next taps won't switch apps."
        case .ready:
            coordinator.purpose == .action
                ? "Return to your app to check it."
                : "Return to your app to insert automatically."
        default:
            "Keeping microphone active for 15 minutes."
        }
    }
}
