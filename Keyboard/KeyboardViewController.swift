import KeyboardCore
import UIKit

/// The extension's entry point. It connects the parts: `KeyboardEngine`
/// decides what a key press does, `Autocomplete` suggests and corrects words
/// and says which letters are likely next, `KeyboardView` and `SuggestionBar`
/// draw them and report presses, and `textDocumentProxy` is the host app's
/// text.
final class KeyboardViewController: UIInputViewController {
    private let layout = KeyboardLayout.english
    private static let userWordsKey = "userWords"
    private let sharedDefaults = KeyboardSettings.sharedDefaults()

    /// Nil until the word list has loaded.
    private var autocomplete: Autocomplete?
    /// What tapping the suggestion bar's prompt does.
    private var userWordAction: Autocomplete.UserWordAction?
    /// The replacement to make when the word being typed is finished, which
    /// the suggestion bar is showing.
    private var pendingAutocorrection: SuggestionBar.Autocorrection?
    private var engine = KeyboardEngine()
    private let suggestionBar = SuggestionBar()
    private let keyboardView = KeyboardView()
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

        loadAutocomplete()
        observeSettingsChanges()

        suggestionBar.onSelect = { [weak self] suggestion in
            self?.accept(suggestion)
        }
        suggestionBar.onKeepTypedWord = { [weak self] in
            self?.keepTypedWord()
        }
        suggestionBar.onPromptTap = { [weak self] in
            self?.performUserWordAction()
        }
        #if DEBUG
        // Marks a development build, so it can be told from an installed release.
        suggestionBar.placeholder = "open ios keyboard"
        #endif

        suggestionBar.translatesAutoresizingMaskIntoConstraints = false
        keyboardView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(suggestionBar)
        view.addSubview(keyboardView)
        let barHeightConstraint = suggestionBar.heightAnchor.constraint(equalToConstant: barHeight)
        let keysHeightConstraint = keyboardView.heightAnchor.constraint(equalToConstant: keysHeight)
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

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        barHeightConstraint?.constant = barHeight
        keysHeightConstraint?.constant = keysHeight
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

    private var keysHeight: CGFloat {
        let rowHeight: CGFloat = isCompact ? 40 : 54
        return rowHeight * 4
    }

    private var contextBefore: String {
        textDocumentProxy.documentContextBeforeInput ?? ""
    }

    private func handle(_ key: Key) {
        let context = contextBefore
        // The correction was worked out when the text was last seen to change.
        // A host app can change it without saying so, and then the correction
        // is for a word that is no longer there.
        let autocorrection = pendingAutocorrection.flatMap {
            $0.typed == Autocomplete.partialWord(in: context) ? $0.replacement : nil
        }
        apply(engine.press(
            key,
            contextBefore: context,
            at: ProcessInfo.processInfo.systemUptime,
            autocorrection: autocorrection
        ))
    }

    private func accept(_ suggestion: String) {
        apply(engine.accept(suggestion: suggestion, contextBefore: contextBefore))
    }

    private func keepTypedWord() {
        apply(engine.keepTypedWord(contextBefore: contextBefore))
    }

    /// Reading the word list takes long enough to hold up the keyboard
    /// appearing, so it happens off the main thread. Until it is done the bar
    /// has nothing to offer.
    private func loadAutocomplete() {
        Task { [weak self] in
            var autocomplete = await Task.detached(priority: .userInitiated) { Autocomplete.english }.value
            // The extension's own defaults, which it can write to without full access.
            autocomplete.userWords = UserDefaults.standard.stringArray(forKey: Self.userWordsKey) ?? []
            guard let self else { return }
            autocomplete.autoCapitalizesWords = KeyboardSettings.load(from: self.sharedDefaults)
                .allowsWordAutoCapitalization
            self.autocomplete = autocomplete
            self.render()
        }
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

    private func performUserWordAction() {
        switch userWordAction {
        case .add(let word): autocomplete?.addUserWord(word)
        case .remove(let word): autocomplete?.removeUserWord(word)
        case nil: return
        }
        UserDefaults.standard.set(autocomplete?.userWords ?? [], forKey: Self.userWordsKey)
        render()
    }

    private func apply(_ edits: [TextEdit]) {
        for edit in edits {
            switch edit {
            case .insert(let text):
                textDocumentProxy.insertText(text)
            case .deleteBackward:
                textDocumentProxy.deleteBackward()
            }
        }
        render()
    }

    /// Picks up the host text field's traits, shared settings, and the text
    /// around the cursor.
    private func syncWithHost() {
        let settings = KeyboardSettings.load(from: sharedDefaults)
        autocomplete?.autoCapitalizesWords = settings.allowsWordAutoCapitalization
        engine.autocapitalization = if settings.allowsAutoShift {
            switch textDocumentProxy.autocapitalizationType {
            case .some(.none): .none
            case .words: .words
            case .allCharacters: .allCharacters
            default: .sentences
            }
        } else {
            .none
        }
        engine.contextDidChange(contextBefore)
        render()
    }

    private func render() {
        // A field that turns autocorrection off, or asks for a URL or email
        // address, does not want words suggested, corrected, or letters favored.
        let disablesAutocomplete = textDocumentProxy.autocorrectionType == .no
            || textDocumentProxy.keyboardType == .URL
            || textDocumentProxy.keyboardType == .emailAddress
        let autocomplete = disablesAutocomplete ? nil : autocomplete
        let context = contextBefore
        let returnKeyType = textDocumentProxy.returnKeyType ?? .default
        keyboardView.model = KeyboardView.Model(
            rows: layout.rows(for: engine.page, showsGlobe: needsInputModeSwitchKey),
            shift: engine.shift,
            returnKeyTitle: returnKeyType.title,
            returnKeyIsProminent: returnKeyType != .default,
            characterWeights: engine.page == .letters ? autocomplete?.nextCharacterWeights(for: context) ?? [:] : [:]
        )
        let lookup = autocomplete?.lookup(for: context)
        suggestionBar.suggestions = lookup?.suggestions ?? []
        if !engine.isAutocorrectionSuppressed(for: context),
           let replacement = lookup?.autocorrection {
            pendingAutocorrection = SuggestionBar.Autocorrection(
                typed: String(Autocomplete.partialWord(in: context)),
                replacement: replacement
            )
        } else {
            pendingAutocorrection = nil
        }
        suggestionBar.autocorrection = pendingAutocorrection
        userWordAction = autocomplete?.userWordAction(for: context)
        suggestionBar.prompt = switch userWordAction {
        case .add(let word): "Add “\(word)”"
        case .remove(let word): "Remove “\(word)”"
        case nil: nil
        }
    }
}

private extension UIReturnKeyType {
    var title: String {
        switch self {
        case .go: "go"
        case .google, .yahoo, .search: "search"
        case .join: "join"
        case .next: "next"
        case .route: "route"
        case .send: "send"
        case .done: "done"
        case .continue: "continue"
        case .emergencyCall: "emergency"
        case .default: "return"
        @unknown default: "return"
        }
    }
}
