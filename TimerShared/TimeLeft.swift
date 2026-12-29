import AlarmKit
import SwiftUI

struct TimeLeft: View {
    let mode: AlarmPresentationState.Mode

    var body: some View {
        Group {
            switch mode {
            case .countdown(let countdown):
                Text(timerInterval: min(countdown.startDate, countdown.fireDate)...countdown.fireDate, countsDown: true)
            case .paused(let paused):
                Text(Self.format(paused.totalCountdownDuration - paused.previouslyElapsedDuration))
            case .alert:
                Text(verbatim: "0:00")
            @unknown default:
                EmptyView()
            }
        }
        .monospacedDigit()
        .multilineTextAlignment(.trailing)
        .lineLimit(1)
        .minimumScaleFactor(0.6)
    }

    private static func format(_ seconds: TimeInterval) -> String {
        let duration = Duration.seconds(max(0, seconds.rounded(.up)))
        return duration.formatted(.time(pattern: seconds >= 3600 ? .hourMinuteSecond : .minuteSecond))
    }
}
