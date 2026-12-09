import Foundation

/// Where the user's choice of input modes is kept between launches.
public protocol InputModePreferences {
    /// The modes the user can switch between, in order. `nil` means all of them.
    var enabledModeIDs: [InputModeID]? { get set }
    /// The mode that was last in use.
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
    private static let enabledKey = "inputModes.enabled"
    private static let activeKey = "inputModes.active"

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public var enabledModeIDs: [InputModeID]? {
        get { defaults.stringArray(forKey: Self.enabledKey)?.compactMap(InputModeID.init) }
        set { defaults.set(newValue?.map(\.description), forKey: Self.enabledKey) }
    }

    public var activeModeID: InputModeID? {
        get { defaults.string(forKey: Self.activeKey).flatMap(InputModeID.init) }
        set { defaults.set(newValue?.description, forKey: Self.activeKey) }
    }
}

/// The keyboard's logic as the extension sees it: it owns the active input
/// method, forwards events to it, switches between the enabled input modes,
/// and keeps the host's marked text in step with the method's composition.
///
/// It knows nothing about UIKit. Events go in with the text before the cursor,
/// and the edits to make to the host's text come out; `state` says what to draw.
public final class KeyboardSession {
    public let registry: InputModeRegistry
    /// The modes the user can switch between. Never empty.
    public private(set) var enabledModes: [InputMode]
    public private(set) var activeMode: InputMode

    /// The host's traits. The session fills in `inputModeSwitchLabel` itself.
    public var traits: HostTraits {
        didSet { updateInputMethodTraits() }
    }

    private var preferences: any InputModePreferences
    /// The only input method alive. Replaced, not kept, on a mode switch, so
    /// a method's data is in memory only while it is in use.
    private var inputMethod: any InputMethod
    /// Word lists by language id, handed to each method of that language.
    private var autocompletes: [String: Autocomplete] = [:]
    /// The marked text the host is showing, as far as the session knows.
    private var markedText = ""
    private var lastEventTime: TimeInterval = 0

    /// - Precondition: `registry` has at least one input mode.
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
        inputMethod = activeMode.keyboardType.makeInputMethod()
        updateInputMethodTraits()
    }

    /// What to draw: the active input method's keys, composition and candidates.
    public var state: InputMethodState { inputMethod.state }

    // MARK: - Events

    /// Handles a key press and returns the edits to apply, in order.
    ///
    /// - Parameters:
    ///   - contextBefore: The text before the cursor, as far back as the host
    ///     app provides it.
    ///   - time: When the press happened, on any monotonic clock.
    public func press(_ key: KeyAction, contextBefore: String, at time: TimeInterval) -> [TextEdit] {
        if key == .nextInputMode {
            lastEventTime = time
            return switchToNextMode(contextBefore: contextBefore)
        }
        return send(.key(key), contextBefore: contextBefore, at: time)
    }

    /// Handles the user picking one of `state.candidates`.
    public func select(_ candidate: Candidate, contextBefore: String, at time: TimeInterval) -> [TextEdit] {
        send(.candidate(candidate), contextBefore: contextBefore, at: time)
    }

    /// Handles the user picking one of `state.wordSuggestions`.
    public func selectSuggestion(_ word: String, contextBefore: String, at time: TimeInterval) -> [TextEdit] {
        send(.suggestion(word), contextBefore: contextBefore, at: time)
    }

    /// Finishes the word being typed as it is, instead of making the
    /// autocorrection `state.wordSuggestions` offers.
    public func keepTypedWord(contextBefore: String, at time: TimeInterval) -> [TextEdit] {
        send(.keepTypedWord, contextBefore: contextBefore, at: time)
    }

    /// Handles the user picking one of `state.alternatives`.
    public func selectAlternative(
        _ alternative: Candidate,
        contextBefore: String,
        at time: TimeInterval
    ) -> [TextEdit] {
        send(.alternative(alternative), contextBefore: contextBefore, at: time)
    }

    /// Call when the text or cursor may have changed for a reason other than
    /// the edits this session returned, such as the user moving the cursor or
    /// the keyboard appearing. Calling it for the session's own edits too, as
    /// the system does, is fine.
    @discardableResult
    public func contextDidChange(_ contextBefore: String) -> [TextEdit] {
        let edits = inputMethod.handle(
            .contextChanged,
            context: InputContext(textBefore: contextBefore, time: lastEventTime)
        )
        if edits.isEmpty, !markedText.isEmpty, inputMethod.state.markedText.isEmpty {
            // The method dropped its composition because the host's text moved
            // on without it. The host has settled its marked text by then, and
            // clearing it now would act wherever the cursor has gone, where it
            // could wipe out a selection.
            markedText = ""
            return []
        }
        return syncingMarkedText(edits)
    }

    /// Commits or drops whatever is being composed. Call when the keyboard is
    /// going away.
    public func endComposition(contextBefore: String) -> [TextEdit] {
        send(.endComposition, contextBefore: contextBefore, at: lastEventTime)
    }

    private func send(_ event: InputEvent, contextBefore: String, at time: TimeInterval) -> [TextEdit] {
        lastEventTime = time
        let edits = inputMethod.handle(event, context: InputContext(textBefore: contextBefore, time: time))
        return syncingMarkedText(edits)
    }

    /// Adds the edits that bring the host's marked text in line with the input
    /// method's composition.
    private func syncingMarkedText(_ edits: [TextEdit]) -> [TextEdit] {
        var edits = edits
        if !markedText.isEmpty, let first = edits.first {
            // An insert replaces the marked text by itself. Anything else
            // would act on the marked text, so that has to go first.
            if case .insert = first {} else {
                edits.insert(.setMarkedText(""), at: 0)
            }
            markedText = ""
        }
        let wanted = inputMethod.state.markedText
        if wanted != markedText {
            edits.append(.setMarkedText(wanted))
            markedText = wanted
        }
        return edits
    }

    // MARK: - Word lists

    /// Sets the words the input methods of a language suggest and correct to,
    /// such as once they have loaded or the user has added one of their own.
    /// `nil` takes them away.
    public func setAutocomplete(_ autocomplete: Autocomplete?, forLanguage languageID: String) {
        autocompletes[languageID] = autocomplete
        if activeMode.language.id == languageID {
            inputMethod.autocomplete = autocomplete
        }
    }

    // MARK: - Input modes

    /// Switches to the enabled mode after the active one, wrapping around.
    /// Returns the edits that finish what the old mode was composing.
    public func switchToNextMode(contextBefore: String) -> [TextEdit] {
        guard let nextMode else { return [] }
        return activate(nextMode, contextBefore: contextBefore)
    }

    /// Switches to an enabled mode. Does nothing if `id` is not enabled.
    public func activate(_ id: InputModeID, contextBefore: String) -> [TextEdit] {
        guard id != activeMode.id, let mode = enabledModes.first(where: { $0.id == id }) else { return [] }
        return activate(mode, contextBefore: contextBefore)
    }

    /// Sets which modes the user can switch between and saves the choice.
    /// Unknown ids are dropped; if none are left, every mode is enabled. If
    /// the active mode is no longer enabled, the first enabled one takes over.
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
        // Assigning releases the old method, and its data, before the new
        // method has loaded anything.
        inputMethod = mode.keyboardType.makeInputMethod()
        inputMethod.autocomplete = autocompletes[mode.language.id]
        updateInputMethodTraits()
        _ = inputMethod.handle(
            .contextChanged,
            context: InputContext(textBefore: edits.applied(to: contextBefore), time: lastEventTime)
        )
        return edits
    }

    private func updateInputMethodTraits() {
        var traits = traits
        traits.inputModeSwitchLabel = nextMode?.shortLabel
        if inputMethod.traits != traits {
            inputMethod.traits = traits
        }
    }

    /// The mode the switch key leads to, or `nil` when there is only one.
    private var nextMode: InputMode? {
        guard enabledModes.count > 1 else { return nil }
        let index = enabledModes.firstIndex { $0.id == activeMode.id } ?? 0
        return enabledModes[(index + 1) % enabledModes.count]
    }

    private static func enabledModes(in registry: InputModeRegistry, ids: [InputModeID]?) -> [InputMode] {
        let enabled = (ids ?? []).compactMap { registry.mode($0) }
        return enabled.isEmpty ? registry.modes : enabled
    }
}
