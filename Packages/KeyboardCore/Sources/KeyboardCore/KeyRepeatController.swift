/// Coordinates touch-bound key auto-repeat (such as holding backspace) so synchronous
/// layout rebuilds, lost touch-end events, or view transitions can never leave an orphaned timer running.
@MainActor
public final class KeyRepeatController<TouchID: Hashable> {
    public typealias CancelSchedule = @MainActor () -> Void
    /// Schedules periodic ticks and returns a closure that invalidates the underlying timer.
    /// Returning `false` from `onTick` tells the scheduler to invalidate itself immediately.
    public typealias Schedule = (_ onTick: @escaping @MainActor () -> Bool) -> CancelSchedule

    public private(set) var activeTouchID: TouchID?
    public var isRepeating: Bool { activeScheduleCancel != nil }

    private let schedule: Schedule
    private var activeScheduleCancel: CancelSchedule?
    private var generation: UInt64 = 0

    public init(schedule: @escaping Schedule) {
        self.schedule = schedule
    }

    /// Arms repeat scheduling before running `onTrigger` so any re-entrant `cancel()`
    /// (for example, a synchronous layout rebuild triggered by deleting the final composing key)
    /// cancels the schedule instead of leaving an orphaned timer behind.
    public func begin(
        for touchID: TouchID,
        canContinue: @escaping () -> Bool,
        onStale: @escaping (TouchID) -> Void = { _ in },
        onTrigger: @escaping () -> Void
    ) {
        cancel()
        generation &+= 1
        let token = generation
        activeTouchID = touchID
        activeScheduleCancel = schedule { [weak self] in
            guard let self else { return false }
            return self.handleTick(
                token: token,
                touchID: touchID,
                canContinue: canContinue,
                onStale: onStale,
                onTrigger: onTrigger
            )
        }
        onTrigger()
    }

    public func cancel(for touchID: TouchID) {
        guard activeTouchID == touchID else { return }
        cancel()
    }

    public func cancel() {
        generation &+= 1
        let cancelSchedule = activeScheduleCancel
        activeScheduleCancel = nil
        activeTouchID = nil
        cancelSchedule?()
    }

    private func handleTick(
        token: UInt64,
        touchID: TouchID,
        canContinue: () -> Bool,
        onStale: (TouchID) -> Void,
        onTrigger: () -> Void
    ) -> Bool {
        guard generation == token, activeTouchID == touchID else { return false }
        guard canContinue() else {
            cancel()
            onStale(touchID)
            return false
        }
        onTrigger()
        return generation == token && activeScheduleCancel != nil
    }
}
