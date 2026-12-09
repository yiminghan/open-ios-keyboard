import KeyboardCore
import UIKit

/// The extension's entry point. It connects the parts: `KeyboardSession` runs
/// the active language's input method and says what to draw, `Autocomplete`
/// gives English its word suggestions and corrections, `KeyboardView`,
/// `SuggestionBar` and `CandidateBarView` draw them and report presses, and
/// `textDocumentProxy` is the host app's text.
final class KeyboardViewController: UIInputViewController {
    private static let userWordsKey = "userWords"
    /// The language `Autocomplete.english` is for.
    private static let englishID = English().id

    /// Settings shared with the host app through the App Group.
    private let sharedDefaults = KeyboardSettings.sharedDefaults()
    private var settings = KeyboardSettings()
    // The input modes are kept in the extension's own defaults, which it can
    // write to without full access.
    private let session = KeyboardSession(preferences: UserDefaultsInputModePreferences())
    /// Nil until the word list has loaded.
    private var autocomplete: Autocomplete?
    private let keyboardView = KeyboardView()
    /// The bar above the keys shows words for the one being typed, unless the
    /// input method is composing, when the candidate bar takes its place.
    private let suggestionBar = SuggestionBar()
    private let candidateBar = CandidateBarView()
    private var barHeightConstraint: NSLayoutConstraint?
    private var keysHeightConstraint: NSLayoutConstraint?

    override func viewDidLoad() {
        super.viewDidLoad()

        keyboardView.onKeyPress = { [weak self] key in
            self?.handle(key)
        }
        keyboardView.globeButton.addTarget(
            self,
            action: #selector(handleInputModeList(from:with:)),
            for: .allTouchEvents
        )

        keyboardView.onSelectAlternative = { [weak self] alternative in
            guard let self else { return }
            apply(session.selectAlternative(alternative, contextBefore: contextBefore, at: now))
        }

        candidateBar.onSelect = { [weak self] candidate in
            guard let self else { return }
            apply(session.select(candidate, contextBefore: contextBefore, at: now))
        }

        suggestionBar.onSelect = { [weak self] suggestion in
            guard let self else { return }
            apply(session.selectSuggestion(suggestion, contextBefore: contextBefore, at: now))
        }
        suggestionBar.onKeepTypedWord = { [weak self] in
            guard let self else { return }
            apply(session.keepTypedWord(contextBefore: contextBefore, at: now))
        }
        suggestionBar.onPromptTap = { [weak self] in
            self?.performUserWordAction()
        }
        #if DEBUG
        // Marks a development build, so it can be told from an installed release.
        suggestionBar.placeholder = "open ios keyboard"
        #endif

        settings = KeyboardSettings.load(from: sharedDefaults)
        loadAutocomplete()
        observeSettingsChanges()

        suggestionBar.translatesAutoresizingMaskIntoConstraints = false
        candidateBar.translatesAutoresizingMaskIntoConstraints = false
        keyboardView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(suggestionBar)
        view.addSubview(candidateBar)
        view.addSubview(keyboardView)
        // Zero while the input method has nothing to show in the bar.
        let barHeightConstraint = suggestionBar.heightAnchor.constraint(equalToConstant: 0)
        let keysHeightConstraint = keyboardView.heightAnchor.constraint(equalToConstant: 0)
        // Just below required, so they yield while the system is still sizing
        // the keyboard instead of logging a constraint conflict.
        barHeightConstraint.priority = .required - 1
        keysHeightConstraint.priority = .required - 1
        self.barHeightConstraint = barHeightConstraint
        self.keysHeightConstraint = keysHeightConstraint
        NSLayoutConstraint.activate([
            suggestionBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            suggestionBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            suggestionBar.topAnchor.constraint(equalTo: view.topAnchor),
            candidateBar.leadingAnchor.constraint(equalTo: suggestionBar.leadingAnchor),
            candidateBar.trailingAnchor.constraint(equalTo: suggestionBar.trailingAnchor),
            candidateBar.topAnchor.constraint(equalTo: suggestionBar.topAnchor),
            candidateBar.bottomAnchor.constraint(equalTo: suggestionBar.bottomAnchor),
            keyboardView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            keyboardView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            keyboardView.topAnchor.constraint(equalTo: suggestionBar.bottomAnchor),
            keyboardView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            barHeightConstraint,
            keysHeightConstraint,
        ])
    }

    deinit {
        CFNotificationCenterRemoveObserver(
            CFNotificationCenterGetDarwinNotifyCenter(),
            Unmanaged.passUnretained(self).toOpaque(),
            CFNotificationName(KeyboardSettings.didChangeNotificationName as CFString),
            nil
        )
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        syncWithHost()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        apply(session.endComposition(contextBefore: contextBefore))
    }

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        // `needsInputModeSwitchKey` is only reliable once the view is on screen.
        render()
    }

    override func textDidChange(_ textInput: (any UITextInput)?) {
        super.textDidChange(textInput)
        syncWithHost()
    }

    // MARK: -

    /// Compact height means an iPhone in landscape.
    private var isCompact: Bool {
        traitCollection.verticalSizeClass == .compact
    }

    private var barHeight: CGFloat {
        isCompact ? 36 : 44
    }

    private var rowHeight: CGFloat {
        isCompact ? 40 : 54
    }

    private var contextBefore: String {
        textDocumentProxy.documentContextBeforeInput ?? ""
    }

    private var now: TimeInterval {
        ProcessInfo.processInfo.systemUptime
    }

    private func handle(_ key: KeyAction) {
        apply(session.press(key, contextBefore: contextBefore, at: now))
    }

    /// Reading the word list takes long enough to hold up the keyboard
    /// appearing, so it happens off the main thread. Until it is done English
    /// has nothing to suggest.
    private func loadAutocomplete() {
        Task { [weak self] in
            var autocomplete = await Task.detached(priority: .userInitiated) { Autocomplete.english }.value
            // The extension's own defaults, which it can write to without full access.
            autocomplete.userWords = UserDefaults.standard.stringArray(forKey: Self.userWordsKey) ?? []
            guard let self else { return }
            autocomplete.autoCapitalizesWords = settings.allowsWordAutoCapitalization
            setAutocomplete(autocomplete)
            render()
        }
    }

    private func setAutocomplete(_ autocomplete: Autocomplete) {
        self.autocomplete = autocomplete
        session.setAutocomplete(autocomplete, forLanguage: Self.englishID)
    }

    private func observeSettingsChanges() {
        CFNotificationCenterAddObserver(
            CFNotificationCenterGetDarwinNotifyCenter(),
            Unmanaged.passUnretained(self).toOpaque(),
            Self.settingsDidChangeCallback,
            KeyboardSettings.didChangeNotificationName as CFString,
            nil,
            .deliverImmediately
        )
    }

    private static let settingsDidChangeCallback: CFNotificationCallback = { _, observer, _, _, _ in
        guard let observer else { return }
        let controller = Unmanaged<KeyboardViewController>.fromOpaque(observer).takeUnretainedValue()
        Task { @MainActor [weak controller] in
            controller?.syncWithHost()
        }
    }

    /// Adds or removes the user's own word, as the suggestion bar's prompt
    /// offers.
    private func performUserWordAction() {
        guard var autocomplete, let action = session.state.wordSuggestions?.userWordAction else { return }
        switch action {
        case .add(let word): autocomplete.addUserWord(word)
        case .remove(let word): autocomplete.removeUserWord(word)
        }
        UserDefaults.standard.set(autocomplete.userWords, forKey: Self.userWordsKey)
        setAutocomplete(autocomplete)
        render()
    }

    private func apply(_ edits: [TextEdit]) {
        for edit in edits {
            switch edit {
            case .insert(let text):
                textDocumentProxy.insertText(text)
            case .deleteBackward:
                textDocumentProxy.deleteBackward()
            case .setMarkedText(let text):
                if text.isEmpty {
                    textDocumentProxy.setMarkedText("", selectedRange: NSRange(location: 0, length: 0))
                    textDocumentProxy.unmarkText()
                } else {
                    // The range puts the cursor at the end of the marked text.
                    textDocumentProxy.setMarkedText(
                        text,
                        selectedRange: NSRange(location: text.utf16.count, length: 0)
                    )
                }
            }
        }
        render()
    }

    /// Picks up the shared settings and the text around the cursor. The host
    /// text field's traits are picked up on every `render`.
    private func syncWithHost() {
        settings = KeyboardSettings.load(from: sharedDefaults)
        if var autocomplete, autocomplete.autoCapitalizesWords != settings.allowsWordAutoCapitalization {
            autocomplete.autoCapitalizesWords = settings.allowsWordAutoCapitalization
            setAutocomplete(autocomplete)
        }
        render()
        apply(session.contextDidChange(contextBefore))
    }

    private func render() {
        let fieldAutocapitalization: Autocapitalization = switch textDocumentProxy.autocapitalizationType {
        case .some(.none): .none
        case .words: .words
        case .allCharacters: .allCharacters
        default: .sentences
        }
        // A field that turns autocorrection off, or asks for a URL or email
        // address, does not want words suggested, corrected, or letters favored.
        let allowsAutocorrection = textDocumentProxy.autocorrectionType != .no
            && textDocumentProxy.keyboardType != .URL
            && textDocumentProxy.keyboardType != .emailAddress
        let traits = HostTraits(
            autocapitalization: settings.autocapitalization(forField: fieldAutocapitalization),
            returnKeyType: (textDocumentProxy.returnKeyType ?? .default).core,
            showsGlobeKey: needsInputModeSwitchKey,
            allowsAutocorrection: allowsAutocorrection
        )
        if session.traits != traits {
            session.traits = traits
        }

        let state = session.state
        keyboardView.layout = state.layout
        keyboardView.alternatives = state.alternatives
        keyboardView.characterWeights = state.characterWeights

        let composingText = state.composition?.presentation == .bar ? state.composition?.text : nil
        let showsCandidates = composingText != nil || !state.candidates.isEmpty
        candidateBar.model = CandidateBarView.Model(composingText: composingText, candidates: state.candidates)
        candidateBar.isHidden = !showsCandidates

        let suggestions = state.wordSuggestions
        suggestionBar.suggestions = suggestions?.words ?? []
        suggestionBar.autocorrection = suggestions?.autocorrection.map {
            SuggestionBar.Autocorrection(typed: $0.typed, replacement: $0.replacement)
        }
        suggestionBar.prompt = switch suggestions?.userWordAction {
        case .add(let word): "Add “\(word)”"
        case .remove(let word): "Remove “\(word)”"
        case nil: nil
        }
        suggestionBar.isHidden = showsCandidates || !state.showsCandidateBar

        barHeightConstraint?.constant = state.showsCandidateBar ? barHeight : 0
        keysHeightConstraint?.constant = CGFloat(state.layout.rows) * rowHeight
    }
}

private extension UIReturnKeyType {
    var core: ReturnKeyType {
        switch self {
        case .go: .go
        case .google, .yahoo, .search: .search
        case .join: .join
        case .next: .next
        case .route: .route
        case .send: .send
        case .done: .done
        case .continue: .continue
        case .emergencyCall: .emergencyCall
        case .default: .default
        @unknown default: .default
        }
    }
}
