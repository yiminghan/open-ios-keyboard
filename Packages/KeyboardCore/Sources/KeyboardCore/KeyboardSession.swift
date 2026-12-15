import Foundation

public protocol InputModePreferences {
    /// Ordered mode IDs. `nil` enables every mode.
    var enabledModeIDs: [InputModeID]? { get set }
    var activeModeID: InputModeID? { get set }
}

public struct InMemoryInputModePreferences: InputModePreferences {
    public var enabledModeIDs: [InputModeID]?
    public var activeModeID: InputModeID?

    public init(enabledModeIDs: [InputModeID]? = nil, activeModeID: InputModeID? = nil) {
        self.enabledModeIDs = enabledModeIDs
        self.activeModeID = activeModeID
    }
}

public struct UserDefaultsInputModePreferences: InputModePreferences {
    private let defaults: UserDefaults
    private static let enabledModeIDsKey = "inputModes.enabled"
    private static let activeModeIDKey = "inputModes.active"

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public var enabledModeIDs: [InputModeID]? {
        get { defaults.stringArray(forKey: Self.enabledModeIDsKey)?.compactMap(InputModeID.init) }
        set { defaults.set(newValue?.map(\.description), forKey: Self.enabledModeIDsKey) }
    }

    public var activeModeID: InputModeID? {
        get { defaults.string(forKey: Self.activeModeIDKey).flatMap(InputModeID.init) }
        set { defaults.set(newValue?.description, forKey: Self.activeModeIDKey) }
    }
}

public final class KeyboardSession {
    public let registry: InputModeRegistry
    /// Always contains at least one mode.
    public private(set) var enabledModes: [InputMode]
    public private(set) var activeMode: InputMode

    /// The session supplies its own input-mode switch label.
    public var traits: HostTraits {
        didSet { updateInputMethodTraits() }
    }
    public var onUserWordsDidChange: ((_ languageID: String, _ userWords: [String]) -> Void)?

    private var preferences: any InputModePreferences
    private var activeInputMethod: any InputMethod
    private var autocompleteByLanguageID: [String: Autocomplete] = [:]
    private var expectedHostMarkedText = ""
    private var lastEventTime: TimeInterval = 0

    /// - Precondition: The registry has at least one input mode.
    public init(
        registry: InputModeRegistry = .standard,
        preferences: any InputModePreferences = InMemoryInputModePreferences(),
        traits: HostTraits = HostTraits()
    ) {
        let enabledModes = Self.enabledModes(in: registry, ids: preferences.enabledModeIDs)
        precondition(!enabledModes.isEmpty, "The registry has no input modes")
        self.registry = registry
        self.preferences = preferences
        self.traits = traits
        self.enabledModes = enabledModes
        activeMode = enabledModes.first { $0.id == preferences.activeModeID } ?? enabledModes[0]
        activeInputMethod = activeMode.keyboardType.makeInputMethod()
        updateInputMethodTraits()
    }

    public var state: InputMethodState { activeInputMethod.state }

    public func press(
        _ key: KeyAction,
        contextBefore: String,
        at time: TimeInterval,
        touchPoint: TouchPoint? = nil
    ) -> [TextEdit] {
        if key == .globe {
            lastEventTime = time
            return switchToNextMode(contextBefore: contextBefore)
        }
        return send(.key(key), contextBefore: contextBefore, at: time, touchPoint: touchPoint)
    }

    public func select(_ candidate: Candidate, contextBefore: String, at time: TimeInterval) -> [TextEdit] {
        send(.candidate(candidate), contextBefore: contextBefore, at: time)
    }

    public func selectSuggestion(_ word: String, contextBefore: String, at time: TimeInterval) -> [TextEdit] {
        send(.suggestion(word), contextBefore: contextBefore, at: time)
    }

    public func keepTypedWord(contextBefore: String, at time: TimeInterval) -> [TextEdit] {
        send(.keepTypedWord, contextBefore: contextBefore, at: time)
    }

    public func selectAlternative(
        _ alternative: Candidate,
        contextBefore: String,
        at time: TimeInterval
    ) -> [TextEdit] {
        send(.alternative(alternative), contextBefore: contextBefore, at: time)
    }

    /// Accepts both external context changes and system echoes of keyboard edits.
    @discardableResult
    public func contextDidChange(_ contextBefore: String) -> [TextEdit] {
        let edits = activeInputMethod.handle(
            .contextChanged,
            context: InputContext(textBefore: contextBefore, time: lastEventTime)
        )
        syncAutocompleteFromActiveInputMethod()
        if edits.isEmpty, !expectedHostMarkedText.isEmpty, activeInputMethod.state.markedText.isEmpty {
            // The host already settled the composition. Clearing it now risks deleting the new selection.
            expectedHostMarkedText = ""
            return []
        }
        return syncingHostMarkedText(edits)
    }

    /// Call on dismissal to settle any pending composition.
    public func endComposition(contextBefore: String) -> [TextEdit] {
        send(.endComposition, contextBefore: contextBefore, at: lastEventTime)
    }

    private func send(
        _ event: InputEvent,
        contextBefore: String,
        at time: TimeInterval,
        touchPoint: TouchPoint? = nil
    ) -> [TextEdit] {
        lastEventTime = time
        let edits = activeInputMethod.handle(
            event,
            context: InputContext(textBefore: contextBefore, time: time, touchPoint: touchPoint)
        )
        syncAutocompleteFromActiveInputMethod()
        return syncingHostMarkedText(edits)
    }

    private func syncAutocompleteFromActiveInputMethod() {
        let languageID = activeMode.language.id
        guard let updated = activeInputMethod.autocomplete,
              autocompleteByLanguageID[languageID]?.userWords != updated.userWords
        else { return }
        autocompleteByLanguageID[languageID] = updated
        onUserWordsDidChange?(languageID, updated.userWords)
    }

    private func syncingHostMarkedText(_ edits: [TextEdit]) -> [TextEdit] {
        var edits = edits
        if !expectedHostMarkedText.isEmpty, let first = edits.first {
            // Inserts replace marked text. Other edits need it cleared first.
            if case .insert = first {} else {
                edits.insert(.setMarkedText(""), at: 0)
            }
            expectedHostMarkedText = ""
        }
        let desiredMarkedText = activeInputMethod.state.markedText
        if desiredMarkedText != expectedHostMarkedText {
            edits.append(.setMarkedText(desiredMarkedText))
            expectedHostMarkedText = desiredMarkedText
        }
        return edits
    }

    public func setAutocomplete(_ autocomplete: Autocomplete?, forLanguage languageID: String) {
        autocompleteByLanguageID[languageID] = autocomplete
        if activeMode.language.id == languageID {
            activeInputMethod.autocomplete = autocomplete
        }
    }

    /// Wraps around and returns the edits that settle the previous mode’s composition.
    public func switchToNextMode(contextBefore: String) -> [TextEdit] {
        guard let nextEnabledMode else { return [] }
        return activate(nextEnabledMode, contextBefore: contextBefore)
    }

    /// Ignores disabled modes.
    public func activate(_ id: InputModeID, contextBefore: String) -> [TextEdit] {
        guard id != activeMode.id, let mode = enabledModes.first(where: { $0.id == id }) else { return [] }
        return activate(mode, contextBefore: contextBefore)
    }

    /// Drops unknown IDs and enables all modes if none resolve. Uses the first enabled mode if needed.
    public func setEnabledModes(_ ids: [InputModeID], contextBefore: String) -> [TextEdit] {
        preferences.enabledModeIDs = ids
        enabledModes = Self.enabledModes(in: registry, ids: ids)
        guard enabledModes.contains(where: { $0.id == activeMode.id }) else {
            return activate(enabledModes[0], contextBefore: contextBefore)
        }
        updateInputMethodTraits()
        return []
    }

    private func activate(_ mode: InputMode, contextBefore: String) -> [TextEdit] {
        let edits = endComposition(contextBefore: contextBefore)
        activeMode = mode
        preferences.activeModeID = mode.id
        activeInputMethod = mode.keyboardType.makeInputMethod()
        activeInputMethod.autocomplete = autocompleteByLanguageID[mode.language.id]
        updateInputMethodTraits()
        _ = activeInputMethod.handle(
            .contextChanged,
            context: InputContext(textBefore: edits.applied(to: contextBefore), time: lastEventTime)
        )
        return edits
    }

    private func updateInputMethodTraits() {
        var traits = traits
        traits.inputModeSwitchLabel = nextEnabledMode?.shortLabel
        if activeInputMethod.traits != traits {
            activeInputMethod.traits = traits
        }
    }

    private var nextEnabledMode: InputMode? {
        guard enabledModes.count > 1 else { return nil }
        let index = enabledModes.firstIndex { $0.id == activeMode.id } ?? 0
        return enabledModes[(index + 1) % enabledModes.count]
    }

    private static func enabledModes(in registry: InputModeRegistry, ids: [InputModeID]?) -> [InputMode] {
        let enabled = (ids ?? []).compactMap { registry.mode($0) }
        return enabled.isEmpty ? registry.modes : enabled
    }
}
