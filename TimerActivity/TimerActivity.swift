import ActivityKit
import AlarmKit
import AppIntents
import SwiftUI
import WidgetKit

@main
struct TimerActivityBundle: WidgetBundle {
    var body: some Widget {
        TimerActivity()
    }
}

/// The running timer on the Lock Screen and in the Dynamic Island. AlarmKit starts, updates and ends it.
struct TimerActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: AlarmAttributes<QuickActionTimerMetadata>.self) { context in
            HStack(spacing: 12) {
                TimerControls(state: context.state)
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 0) {
                    TimerName(attributes: context.attributes)
                    TimeLeft(mode: context.state.mode)
                        .font(.system(size: 36, weight: .light))
                }
            }
            .padding(16)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    TimerControls(state: context.state)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    VStack(alignment: .trailing, spacing: 0) {
                        TimerName(attributes: context.attributes)
                        TimeLeft(mode: context.state.mode)
                            .font(.system(size: 30, weight: .light))
                    }
                    .padding(.trailing, 4)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
                }
            } compactLeading: {
                Image(systemName: "timer").foregroundStyle(.blue)
            } compactTrailing: {
                TimeLeft(mode: context.state.mode)
                    .foregroundStyle(.blue)
                    .frame(maxWidth: 52)
            } minimal: {
                Image(systemName: "timer").foregroundStyle(.blue)
            }
            .keylineTint(.blue)
        }
    }
}

private struct TimerName: View {
    let attributes: AlarmAttributes<QuickActionTimerMetadata>

    var body: some View {
        if let name = attributes.metadata?.name, !name.isEmpty {
            Text(name)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }
}

private struct TimerControls: View {
    let state: AlarmPresentationState

    private var isPaused: Bool {
        if case .paused = state.mode { true } else { false }
    }

    var body: some View {
        HStack(spacing: 10) {
            if isPaused {
                button("Resume", symbol: "play.fill", tint: .blue, intent: ResumeTimerIntent(id: state.alarmID))
            } else {
                button("Pause", symbol: "pause.fill", tint: .blue, intent: PauseTimerIntent(id: state.alarmID))
            }
            button("Cancel", symbol: "xmark", tint: .gray, intent: CancelTimerIntent(id: state.alarmID))
        }
    }

    private func button(_ title: LocalizedStringKey, symbol: String, tint: Color, intent: some LiveActivityIntent) -> some View {
        Button(intent: intent) {
            Image(systemName: symbol)
                .font(.title3.weight(.semibold))
                .frame(width: 44, height: 44)
                .background(tint.opacity(0.3), in: Circle())
                .foregroundStyle(tint == .gray ? .white : tint)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}
