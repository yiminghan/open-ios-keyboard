import ActivityKit
import AlarmKit
import KeyboardCore
import SwiftUI

/// Starts timers that ring like an alarm. `TimerActivity` draws the countdown; without it the system may drop them.
enum TimerStarter {
    static func start(_ draft: QuickActionDraft) async -> QuickActionFlow.Outcome {
        guard let duration = draft.duration else { return .init(message: "Set a length first.", isError: true) }
        let length = QuickActionTimeParser.displayText(forDuration: duration)
        let name = draft[text: .label]
        let title = LocalizedStringResource(stringLiteral: name.isEmpty ? "\(length) timer" : name)
        let attributes = AlarmAttributes(
            presentation: AlarmPresentation(
                alert: alert(title: title),
                countdown: .init(
                    title: title,
                    pauseButton: AlarmButton(text: "Pause", textColor: .blue, systemImageName: "pause.fill")
                ),
                paused: .init(
                    title: title,
                    resumeButton: AlarmButton(text: "Resume", textColor: .blue, systemImageName: "play.fill")
                )
            ),
            metadata: QuickActionTimerMetadata(name: name),
            tintColor: .blue
        )
        let id = UUID(uuidString: draft.id) ?? UUID()
        do {
            _ = try await AlarmManager.shared.schedule(id: id, configuration: .timer(duration: duration, attributes: attributes))
        } catch {
            return .init(message: "Couldn’t start the timer.", isError: true)
        }
        return .init(message: "Timer started for \(length)", undo: .timer(id: id))
    }

    private static func alert(title: LocalizedStringResource) -> AlarmPresentation.Alert {
        if #available(iOS 26.1, *) { return AlarmPresentation.Alert(title: title) }
        return AlarmPresentation.Alert(
            title: title,
            stopButton: AlarmButton(text: "Stop", textColor: .white, systemImageName: "stop.fill")
        )
    }
}
