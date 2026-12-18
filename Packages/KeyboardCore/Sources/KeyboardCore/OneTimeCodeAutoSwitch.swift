import Foundation

/// Tracks whether OpenKeyboard has already auto-switched away from the current `.oneTimeCode` field.
/// Persists the last switched document ID in extension-local defaults so manually switching back to
/// OpenKeyboard on the same verification code field does not bounce the user away in a loop.
public struct OneTimeCodeAutoSwitchTracker {
    private static let lastDocumentIDKey = "lastAutoSwitchedOneTimeCodeDocumentID"

    private let defaults: UserDefaults
    private var lastSwitchedDocumentID: UUID?

    public init(defaults: UserDefaults) {
        self.defaults = defaults
        self.lastSwitchedDocumentID = defaults.string(forKey: Self.lastDocumentIDKey).flatMap(UUID.init(uuidString:))
    }

    public mutating func shouldAutoSwitch(
        isEnabled: Bool,
        isOneTimeCodeField: Bool,
        documentIdentifier: UUID
    ) -> Bool {
        if !isOneTimeCodeField {
            if let lastSwitchedDocumentID, documentIdentifier != lastSwitchedDocumentID {
                self.lastSwitchedDocumentID = nil
                defaults.removeObject(forKey: Self.lastDocumentIDKey)
            }
            return false
        }

        guard isEnabled else { return false }
        guard documentIdentifier != lastSwitchedDocumentID else { return false }

        lastSwitchedDocumentID = documentIdentifier
        defaults.set(documentIdentifier.uuidString, forKey: Self.lastDocumentIDKey)
        return true
    }
}

/// Visual layout for the top-bar one-tap paste control.
public enum PasteButtonPresentation: Equatable, Sendable {
    case hidden
    /// Centered icon + "Paste" pill shown when the top bar has no suggestions or candidates.
    case labeled
    /// Compact icon-only pill docked on the trailing edge alongside suggestions or punctuation.
    case compact

    public static func resolve(
        hasFullAccess: Bool,
        hasPasteableClipboard: Bool,
        isEmojiPresented: Bool,
        isComposing: Bool,
        hasBarContent: Bool
    ) -> PasteButtonPresentation {
        guard hasFullAccess, hasPasteableClipboard, !isEmojiPresented, !isComposing else {
            return .hidden
        }
        return hasBarContent ? .compact : .labeled
    }
}
