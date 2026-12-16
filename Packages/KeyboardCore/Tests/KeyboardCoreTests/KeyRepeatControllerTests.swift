import Testing
@testable import KeyboardCore

@MainActor
private final class FakeRepeatScheduler {
    @MainActor
    final class ScheduledTimer {
        let onTick: @MainActor () -> Bool
        private(set) var isInvalidated = false

        init(onTick: @escaping @MainActor () -> Bool) {
            self.onTick = onTick
        }

        func invalidate() {
            isInvalidated = true
        }

        /// Simulates RunLoop firing this timer even if it was queued right before invalidation.
        @discardableResult
        func fireUnchecked() -> Bool {
            let shouldContinue = onTick()
            if !shouldContinue {
                invalidate()
            }
            return shouldContinue
        }

        func fireIfActive() {
            guard !isInvalidated else { return }
            _ = fireUnchecked()
        }
    }

    private(set) var timers: [ScheduledTimer] = []

    var activeTimers: [ScheduledTimer] {
        timers.filter { !$0.isInvalidated }
    }

    func schedule(_ onTick: @escaping @MainActor () -> Bool) -> KeyRepeatController<Int>.CancelSchedule {
        let timer = ScheduledTimer(onTick: onTick)
        timers.append(timer)
        return {
            timer.invalidate()
        }
    }

    func tickActive(times: Int = 1) {
        for _ in 0..<times {
            for timer in activeTimers {
                timer.fireIfActive()
            }
        }
    }
}

@Test @MainActor func clearingFinalNineKeyComposingDigitDoesNotLeaveOrphanedBackspaceTimer() {
    let scheduler = FakeRepeatScheduler()
    let controller = KeyRepeatController<Int>(schedule: scheduler.schedule)
    let session = KeyboardSession(
        registry: InputModeRegistry(languages: [SimplifiedChinese()]),
        preferences: InMemoryInputModePreferences()
    )
    var committedText = "你好世界"
    session.contextDidChange(committedText)

    var currentLayout = session.state.layout
    var rebuildCount = 0
    var backspaceCount = 0

    func applyKey(_ action: KeyAction) {
        let edits = session.press(action, contextBefore: committedText, at: 1)
        committedText = edits.applied(to: committedText)
        let nextLayout = session.state.layout
        if !nextLayout.hasSameStructure(as: currentLayout) {
            rebuildCount += 1
            // Mirrors KeyboardView.layout.didSet -> rebuildKeys() -> cancelTrackedTouches().
            controller.cancel()
        }
        currentLayout = nextLayout
    }

    // Type one 9-key Pinyin digit so the keyboard enters composing state.
    applyKey(.character("6"))
    #expect(session.state.composition != nil)
    let rebuildsBeforeBackspace = rebuildCount

    // Tap Backspace once to erase that last composing digit.
    // Regression: previously startRepeatingBackspace() ran after onKeyPress(), so the
    // synchronous rebuildKeys() cleared trackedTouches before the timer was created.
    controller.begin(
        for: 1,
        canContinue: { true },
        onTrigger: {
            backspaceCount += 1
            applyKey(.backspace)
        }
    )

    #expect(backspaceCount == 1)
    #expect(session.state.composition == nil)
    #expect(rebuildCount == rebuildsBeforeBackspace + 1)
    #expect(!controller.isRepeating)
    #expect(scheduler.activeTimers.isEmpty)

    // Even if 20 repeat intervals elapse (or a queued timer fires late), zero extra backspaces fire.
    scheduler.tickActive(times: 20)
    for timer in scheduler.timers {
        #expect(!timer.fireUnchecked())
    }
    #expect(backspaceCount == 1)
    #expect(committedText == "你好世界")
}

@Test @MainActor func holdingBackspaceStopsAtEndOfNineKeyComposition() {
    let scheduler = FakeRepeatScheduler()
    let controller = KeyRepeatController<Int>(schedule: scheduler.schedule)
    let session = KeyboardSession(
        registry: InputModeRegistry(languages: [SimplifiedChinese()]),
        preferences: InMemoryInputModePreferences()
    )
    var committedText = "测试"
    session.contextDidChange(committedText)
    var currentLayout = session.state.layout
    var backspaceCount = 0

    func applyKey(_ action: KeyAction) {
        let edits = session.press(action, contextBefore: committedText, at: 1)
        committedText = edits.applied(to: committedText)
        let nextLayout = session.state.layout
        if !nextLayout.hasSameStructure(as: currentLayout) {
            controller.cancel()
        }
        currentLayout = nextLayout
    }

    applyKey(.character("6"))
    applyKey(.character("4"))
    applyKey(.character("4"))
    #expect(session.state.composition != nil)

    controller.begin(
        for: 1,
        canContinue: { true },
        onTrigger: {
            backspaceCount += 1
            applyKey(.backspace)
        }
    )

    // Initial tap deletes the 3rd digit ("4"); still composing so repeat stays active.
    #expect(backspaceCount == 1)
    #expect(controller.isRepeating)

    // Hold for 20 ticks: deletes 2nd and 1st digits, then stops when composition empties.
    scheduler.tickActive(times: 20)
    #expect(backspaceCount == 3)
    #expect(session.state.composition == nil)
    #expect(!controller.isRepeating)
    #expect(scheduler.activeTimers.isEmpty)
    #expect(committedText == "测试")
}

@Test @MainActor func staleTouchOrHiddenViewStopsRepeatWithoutFiringExtraBackspaces() {
    let scheduler = FakeRepeatScheduler()
    let controller = KeyRepeatController<Int>(schedule: scheduler.schedule)

    var touchStillActive = true
    var triggers = 0
    var staleTouches: [Int] = []

    controller.begin(
        for: 42,
        canContinue: { touchStillActive },
        onStale: { staleTouches.append($0) },
        onTrigger: { triggers += 1 }
    )

    #expect(triggers == 1)
    scheduler.tickActive(times: 2)
    #expect(triggers == 3)

    // Simulate iOS dropping touchesEnded (touch.phase became .ended/.cancelled) or view hiding.
    touchStillActive = false
    scheduler.tickActive(times: 20)

    #expect(triggers == 3)
    #expect(staleTouches == [42])
    #expect(!controller.isRepeating)
    #expect(scheduler.activeTimers.isEmpty)
}

@Test @MainActor func cancelForSpecificTouchIgnoresOtherTouchesAndStopsMatchingTouch() {
    let scheduler = FakeRepeatScheduler()
    let controller = KeyRepeatController<Int>(schedule: scheduler.schedule)
    var triggers = 0

    controller.begin(
        for: 7,
        canContinue: { true },
        onTrigger: { triggers += 1 }
    )

    controller.cancel(for: 99)
    #expect(controller.isRepeating)
    scheduler.tickActive(times: 1)
    #expect(triggers == 2)

    controller.cancel(for: 7)
    #expect(!controller.isRepeating)
    #expect(scheduler.activeTimers.isEmpty)
    scheduler.tickActive(times: 10)
    #expect(triggers == 2)
}

@Test @MainActor func staleTimerFromEarlierPressCannotTriggerOrDisruptNewPress() {
    let scheduler = FakeRepeatScheduler()
    let controller = KeyRepeatController<Int>(schedule: scheduler.schedule)
    var triggers = 0

    controller.begin(for: 1, canContinue: { true }, onTrigger: { triggers += 1 })
    let firstTimer = scheduler.timers[0]

    controller.begin(for: 2, canContinue: { true }, onTrigger: { triggers += 1 })
    #expect(firstTimer.isInvalidated)
    #expect(triggers == 2)

    // Even if the first timer's callback executes late, it must not fire or cancel touch 2.
    #expect(!firstTimer.fireUnchecked())
    #expect(triggers == 2)
    #expect(controller.activeTouchID == 2)
    #expect(controller.isRepeating)

    scheduler.tickActive(times: 1)
    #expect(triggers == 3)
}

@Test @MainActor func deallocatedControllerSelfInvalidatesTimer() {
    let scheduler = FakeRepeatScheduler()
    var triggers = 0

    do {
        let controller = KeyRepeatController<Int>(schedule: scheduler.schedule)
        controller.begin(for: 1, canContinue: { true }, onTrigger: { triggers += 1 })
    }

    #expect(triggers == 1)
    let timer = scheduler.timers[0]
    #expect(!timer.fireUnchecked())
    #expect(timer.isInvalidated)
    #expect(triggers == 1)
}
