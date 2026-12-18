import Foundation
import Testing
@testable import KeyboardCore

@Test func autoSwitchTriggersOncePerOneTimeCodeDocumentAndSurvivesRecreation() throws {
    let suiteName = "org.openkeyboard.tests.otp.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    defer { defaults.removePersistentDomain(forName: suiteName) }

    let otpDoc = UUID()
    var tracker = OneTimeCodeAutoSwitchTracker(defaults: defaults)

    // First focus on a one-time code field auto-switches.
    let firstSwitch = tracker.shouldAutoSwitch(isEnabled: true, isOneTimeCodeField: true, documentIdentifier: otpDoc)
    #expect(firstSwitch)

    // Repeated callbacks for the same document do not switch again.
    let duplicateSwitch = tracker.shouldAutoSwitch(isEnabled: true, isOneTimeCodeField: true, documentIdentifier: otpDoc)
    #expect(!duplicateSwitch)

    // If the keyboard extension is recreated while the user switches back to OpenKeyboard on the same field,
    // it still remembers the document and does not bounce the user away in a loop.
    var recreatedTracker = OneTimeCodeAutoSwitchTracker(defaults: defaults)
    let afterRecreation = recreatedTracker.shouldAutoSwitch(
        isEnabled: true,
        isOneTimeCodeField: true,
        documentIdentifier: otpDoc
    )
    #expect(!afterRecreation)

    // A transient non-OTP callback for the same document ID does not clear the guard.
    let transientNonOtp = recreatedTracker.shouldAutoSwitch(
        isEnabled: true,
        isOneTimeCodeField: false,
        documentIdentifier: otpDoc
    )
    let stillSameDoc = recreatedTracker.shouldAutoSwitch(
        isEnabled: true,
        isOneTimeCodeField: true,
        documentIdentifier: otpDoc
    )
    #expect(!transientNonOtp)
    #expect(!stillSameDoc)

    // Visiting a different normal field clears the guard so returning to an OTP field later auto-switches again.
    let normalDoc = UUID()
    let onNormalDoc = recreatedTracker.shouldAutoSwitch(
        isEnabled: true,
        isOneTimeCodeField: false,
        documentIdentifier: normalDoc
    )
    let returnToOtp = recreatedTracker.shouldAutoSwitch(
        isEnabled: true,
        isOneTimeCodeField: true,
        documentIdentifier: otpDoc
    )
    #expect(!onNormalDoc)
    #expect(returnToOtp)

    // A different OTP field always auto-switches.
    let secondOtpDoc = UUID()
    let onSecondOtp = recreatedTracker.shouldAutoSwitch(
        isEnabled: true,
        isOneTimeCodeField: true,
        documentIdentifier: secondOtpDoc
    )
    #expect(onSecondOtp)
}

@Test func autoSwitchRespectsDisabledSetting() throws {
    let suiteName = "org.openkeyboard.tests.otp.disabled.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    defer { defaults.removePersistentDomain(forName: suiteName) }

    let otpDoc = UUID()
    var tracker = OneTimeCodeAutoSwitchTracker(defaults: defaults)

    let whileDisabled = tracker.shouldAutoSwitch(isEnabled: false, isOneTimeCodeField: true, documentIdentifier: otpDoc)
    #expect(!whileDisabled)
    // Enabling later still allows switching on that field because it never switched while disabled.
    let afterEnabled = tracker.shouldAutoSwitch(isEnabled: true, isOneTimeCodeField: true, documentIdentifier: otpDoc)
    #expect(afterEnabled)
}

@Test func pasteButtonPresentationResolvesCleanlyAcrossStates() {
    // Hidden without Full Access or pasteable clipboard content.
    #expect(
        PasteButtonPresentation.resolve(
            hasFullAccess: false,
            hasPasteableClipboard: true,
            isEmojiPresented: false,
            isComposing: false,
            hasBarContent: false
        ) == .hidden
    )
    #expect(
        PasteButtonPresentation.resolve(
            hasFullAccess: true,
            hasPasteableClipboard: false,
            isEmojiPresented: false,
            isComposing: false,
            hasBarContent: false
        ) == .hidden
    )

    // Hidden in emoji views or during active Pinyin composition.
    #expect(
        PasteButtonPresentation.resolve(
            hasFullAccess: true,
            hasPasteableClipboard: true,
            isEmojiPresented: true,
            isComposing: false,
            hasBarContent: false
        ) == .hidden
    )
    #expect(
        PasteButtonPresentation.resolve(
            hasFullAccess: true,
            hasPasteableClipboard: true,
            isEmojiPresented: false,
            isComposing: true,
            hasBarContent: true
        ) == .hidden
    )

    // Labeled pill when the top bar has no suggestions/candidates, compact icon otherwise.
    #expect(
        PasteButtonPresentation.resolve(
            hasFullAccess: true,
            hasPasteableClipboard: true,
            isEmojiPresented: false,
            isComposing: false,
            hasBarContent: false
        ) == .labeled
    )
    #expect(
        PasteButtonPresentation.resolve(
            hasFullAccess: true,
            hasPasteableClipboard: true,
            isEmojiPresented: false,
            isComposing: false,
            hasBarContent: true
        ) == .compact
    )
}
