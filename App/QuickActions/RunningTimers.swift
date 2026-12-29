import ActivityKit
import AlarmKit
import KeyboardCore
import SwiftUI

/// The timers started from the keyboard that are running, paused or ringing.
/// AlarmKit knows which timers exist, but only their Live Activity knows the name and the time left.
@Observable
@MainActor
final class RunningTimers {
    typealias Attributes = AlarmAttributes<QuickActionTimerMetadata>

    struct Item: Identifiable {
        let alarm: Alarm
        var name = ""
        var mode: AlarmPresentationState.Mode?
        var id: UUID { alarm.id }

        var title: String {
            if !name.isEmpty { return name }
            guard let length = alarm.countdownDuration?.preAlert else { return "Timer" }
            return "\(QuickActionTimeParser.displayText(forDuration: length)) timer"
        }
    }

    private(set) var items: [Item] = []

    func watch() async {
        refresh()
        await withTaskGroup(of: Void.self) { group in
            group.addTask {
                for await _ in AlarmManager.shared.alarmUpdates { await self.refresh() }
            }
            group.addTask {
                await withTaskGroup(of: Void.self) { group in
                    var watched = Set<String>()
                    for id in Activity<Attributes>.activities.map(\.id) where watched.insert(id).inserted {
                        group.addTask { await self.follow(id) }
                    }
                    for await id in Activity<Attributes>.activityUpdates.map(\.id) where watched.insert(id).inserted {
                        group.addTask { await self.follow(id) }
                    }
                }
            }
        }
    }

    private nonisolated func follow(_ activityID: String) async {
        await refresh()
        guard let activity = Activity<Attributes>.activities.first(where: { $0.id == activityID }) else { return }
        for await _ in activity.contentUpdates { await refresh() }
    }

    private func refresh() {
        let activities = Activity<Attributes>.activities
        items = ((try? AlarmManager.shared.alarms) ?? []).map { alarm in
            let activity = activities.first { $0.content.state.alarmID == alarm.id }
            return Item(
                alarm: alarm,
                name: activity?.attributes.metadata?.name ?? "",
                mode: activity?.content.state.mode
            )
        }
        .sorted { $0.id.uuidString < $1.id.uuidString }
    }

    func pause(_ item: Item) { try? AlarmManager.shared.pause(id: item.id) }
    func resume(_ item: Item) { try? AlarmManager.shared.resume(id: item.id) }

    func end(_ item: Item) {
        if item.alarm.state == .alerting {
            try? AlarmManager.shared.stop(id: item.id)
        } else {
            try? AlarmManager.shared.cancel(id: item.id)
        }
        refresh()
    }
}

struct RunningTimersSection: View {
    let timers: RunningTimers

    var body: some View {
        Section("Timers") {
            ForEach(timers.items) { item in row(item) }
        }
    }

    private func row(_ item: RunningTimers.Item) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 0) {
                Text(item.title)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if item.alarm.state == .alerting {
                    Text("Time’s up").font(.title2)
                } else if let mode = item.mode {
                    TimeLeft(mode: mode)
                        .font(.system(size: 34, weight: .light))
                        .multilineTextAlignment(.leading)
                }
            }
            Spacer(minLength: 0)
            switch item.alarm.state {
            case .countdown:
                button("Pause", symbol: "pause.fill", tint: .blue) { timers.pause(item) }
                button("Cancel", symbol: "xmark", tint: .secondary) { timers.end(item) }
            case .paused:
                button("Resume", symbol: "play.fill", tint: .blue) { timers.resume(item) }
                button("Cancel", symbol: "xmark", tint: .secondary) { timers.end(item) }
            default:
                button("Stop", symbol: "stop.fill", tint: .red) { timers.end(item) }
            }
        }
    }

    private func button(
        _ title: LocalizedStringKey, symbol: String, tint: Color, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .frame(width: 44, height: 44)
                .background(tint.opacity(0.15), in: Circle())
                .foregroundStyle(tint)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}
