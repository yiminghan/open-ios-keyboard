import KeyboardCore
import UIKit

final class KeyboardViewController: UIInputViewController {
    private static let userWordsKey = "userWords"
    private static let englishID = English().id
    #if DEBUG
    private static let debugBuildMarker = "open ios keyboard"
    #endif
    // Extension-local defaults remain writable without Allow Full Access.
    private static let localDefaults = UserDefaults.standard

    private static let barDockButtonWidth: CGFloat = 40
    private static let barDockInset: CGFloat = 48

    private let sharedDefaults = KeyboardSettings.sharedDefaults()
    private lazy var alignmentStore = KeyboardAlignmentStore(
        sharedDefaults: sharedDefaults,
        localDefaults: Self.localDefaults
    )
    private var settings = KeyboardSettings()
    private var keyboardAlignment: KeyboardAlignment = .full
    private var foldedWidth: CGFloat?
    private var lastOneHandedLayout: OneHandedLayout?
    private let session = KeyboardSession(
        preferences: UserDefaultsInputModePreferences(defaults: KeyboardViewController.localDefaults)
    )
    private var autocomplete: Autocomplete?
    private let dockContainer = UIView()
    private let topBarContainer = UIView()
    private let keyboardView = KeyboardView()
    private let suggestionBar = SuggestionBar()
    private let candidateBar = CandidateBarView()
    private lazy var leftDockButton = OneHandedBarButton(
        symbolName: "keyboard.onehanded.left",
        accessibilityLabel: "Shift keyboard left"
    ) { [weak self] in
        self?.setKeyboardAlignment(.left, animated: true)
    }
    private lazy var rightDockButton = OneHandedBarButton(
        symbolName: "keyboard.onehanded.right",
        accessibilityLabel: "Shift keyboard right"
    ) { [weak self] in
        self?.setKeyboardAlignment(.right, animated: true)
    }
    private let gutterView = OneHandedGutterView()
    private var barHeightConstraint: NSLayoutConstraint?
    private var keysHeightConstraint: NSLayoutConstraint?
    private var dockLeftConstraint: NSLayoutConstraint?
    private var dockRightConstraint: NSLayoutConstraint?
    private var barContentLeftConstraint: NSLayoutConstraint?
    private var barContentRightConstraint: NSLayoutConstraint?
    private var gutterLeftConstraint: NSLayoutConstraint?
    private var gutterRightConstraint: NSLayoutConstraint?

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
        session.onUserWordsDidChange = { [weak self] languageID, userWords in
            guard let self, languageID == Self.englishID else { return }
            autocomplete?.userWords = userWords
            Self.localDefaults.set(userWords, forKey: Self.userWordsKey)
        }
        #if DEBUG
        suggestionBar.placeholder = Self.debugBuildMarker
        #endif

        settings = KeyboardSettings.load(from: sharedDefaults)
        keyboardAlignment = alignmentStore.load()
        foldedWidth = alignmentStore.loadFoldedWidth()
        loadAutocomplete()
        observeSettingsChanges()

        gutterView.onSelectAlignment = { [weak self] alignment in
            self?.setKeyboardAlignment(alignment, animated: true)
        }
        gutterView.isHidden = true
        leftDockButton.isHidden = true
        rightDockButton.isHidden = true

        dockContainer.translatesAutoresizingMaskIntoConstraints = false
        topBarContainer.translatesAutoresizingMaskIntoConstraints = false
        suggestionBar.translatesAutoresizingMaskIntoConstraints = false
        candidateBar.translatesAutoresizingMaskIntoConstraints = false
        keyboardView.translatesAutoresizingMaskIntoConstraints = false
        leftDockButton.translatesAutoresizingMaskIntoConstraints = false
        rightDockButton.translatesAutoresizingMaskIntoConstraints = false
        gutterView.translatesAutoresizingMaskIntoConstraints = false

        view.addSubview(gutterView)
        view.addSubview(dockContainer)
        dockContainer.addSubview(topBarContainer)
        topBarContainer.addSubview(suggestionBar)
        topBarContainer.addSubview(candidateBar)
        topBarContainer.addSubview(leftDockButton)
        topBarContainer.addSubview(rightDockButton)
        dockContainer.addSubview(keyboardView)

        let barHeightConstraint = topBarContainer.heightAnchor.constraint(equalToConstant: 0)
        let keysHeightConstraint = keyboardView.heightAnchor.constraint(equalToConstant: 0)
        let dockLeftConstraint = dockContainer.leftAnchor.constraint(equalTo: view.leftAnchor)
        let dockRightConstraint = dockContainer.rightAnchor.constraint(equalTo: view.rightAnchor)
        let barContentLeftConstraint = suggestionBar.leftAnchor.constraint(equalTo: topBarContainer.leftAnchor)
        let barContentRightConstraint = suggestionBar.rightAnchor.constraint(equalTo: topBarContainer.rightAnchor)
        let gutterLeftConstraint = gutterView.leftAnchor.constraint(equalTo: view.leftAnchor)
        let gutterRightConstraint = gutterView.rightAnchor.constraint(equalTo: view.rightAnchor)
        // Below .required to avoid conflicts while iOS sizes the keyboard.
        barHeightConstraint.priority = .required - 1
        keysHeightConstraint.priority = .required - 1
        dockLeftConstraint.priority = .required - 1
        dockRightConstraint.priority = .required - 1
        barContentLeftConstraint.priority = .required - 1
        barContentRightConstraint.priority = .required - 1
        gutterLeftConstraint.priority = .required - 1
        gutterRightConstraint.priority = .required - 1
        self.barHeightConstraint = barHeightConstraint
        self.keysHeightConstraint = keysHeightConstraint
        self.dockLeftConstraint = dockLeftConstraint
        self.dockRightConstraint = dockRightConstraint
        self.barContentLeftConstraint = barContentLeftConstraint
        self.barContentRightConstraint = barContentRightConstraint
        self.gutterLeftConstraint = gutterLeftConstraint
        self.gutterRightConstraint = gutterRightConstraint
        NSLayoutConstraint.activate([
            dockLeftConstraint,
            dockRightConstraint,
            dockContainer.topAnchor.constraint(equalTo: view.topAnchor),
            dockContainer.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            topBarContainer.leftAnchor.constraint(equalTo: dockContainer.leftAnchor),
            topBarContainer.rightAnchor.constraint(equalTo: dockContainer.rightAnchor),
            topBarContainer.topAnchor.constraint(equalTo: dockContainer.topAnchor),
            barContentLeftConstraint,
            barContentRightConstraint,
            suggestionBar.topAnchor.constraint(equalTo: topBarContainer.topAnchor),
            suggestionBar.bottomAnchor.constraint(equalTo: topBarContainer.bottomAnchor),
            candidateBar.leftAnchor.constraint(equalTo: suggestionBar.leftAnchor),
            candidateBar.rightAnchor.constraint(equalTo: suggestionBar.rightAnchor),
            candidateBar.topAnchor.constraint(equalTo: suggestionBar.topAnchor),
            candidateBar.bottomAnchor.constraint(equalTo: suggestionBar.bottomAnchor),
            leftDockButton.leftAnchor.constraint(equalTo: topBarContainer.leftAnchor, constant: 4),
            leftDockButton.topAnchor.constraint(equalTo: topBarContainer.topAnchor),
            leftDockButton.bottomAnchor.constraint(equalTo: topBarContainer.bottomAnchor),
            leftDockButton.widthAnchor.constraint(equalToConstant: Self.barDockButtonWidth),
            rightDockButton.rightAnchor.constraint(equalTo: topBarContainer.rightAnchor, constant: -4),
            rightDockButton.topAnchor.constraint(equalTo: topBarContainer.topAnchor),
            rightDockButton.bottomAnchor.constraint(equalTo: topBarContainer.bottomAnchor),
            rightDockButton.widthAnchor.constraint(equalToConstant: Self.barDockButtonWidth),
            keyboardView.leftAnchor.constraint(equalTo: dockContainer.leftAnchor),
            keyboardView.rightAnchor.constraint(equalTo: dockContainer.rightAnchor),
            keyboardView.topAnchor.constraint(equalTo: topBarContainer.bottomAnchor),
            keyboardView.bottomAnchor.constraint(equalTo: dockContainer.bottomAnchor),
            gutterLeftConstraint,
            gutterRightConstraint,
            gutterView.topAnchor.constraint(equalTo: keyboardView.topAnchor),
            gutterView.bottomAnchor.constraint(equalTo: keyboardView.bottomAnchor),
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

    private var isCompactHeight: Bool {
        traitCollection.verticalSizeClass == .compact
    }

    private var barHeight: CGFloat {
        isCompactHeight ? 34 : 38
    }

    private var rowHeight: CGFloat {
        isCompactHeight ? 42 : 56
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

    private func loadAutocomplete() {
        Task { [weak self] in
            var autocomplete = await Task.detached(priority: .userInitiated) { Autocomplete.english }.value
            autocomplete.userWords = Self.localDefaults.stringArray(forKey: Self.userWordsKey) ?? []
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

    private func performUserWordAction() {
        guard var autocomplete, let action = session.state.wordSuggestions?.userWordAction else { return }
        switch action {
        case .add(let word): autocomplete.addUserWord(word)
        case .remove(let word): autocomplete.removeUserWord(word)
        }
        Self.localDefaults.set(autocomplete.userWords, forKey: Self.userWordsKey)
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
                    let cursorAtEnd = NSRange(location: text.utf16.count, length: 0)
                    textDocumentProxy.setMarkedText(text, selectedRange: cursorAtEnd)
                }
            }
        }
        render()
    }

    private func syncWithHost() {
        settings = KeyboardSettings.load(from: sharedDefaults)
        if let syncedAlignment = alignmentStore.syncFromShared() {
            keyboardAlignment = syncedAlignment
        }
        if var autocomplete, autocomplete.autoCapitalizesWords != settings.allowsWordAutoCapitalization {
            autocomplete.autoCapitalizesWords = settings.allowsWordAutoCapitalization
            setAutocomplete(autocomplete)
        }
        render()
        apply(session.contextDidChange(contextBefore))
    }

    private func setKeyboardAlignment(_ alignment: KeyboardAlignment, animated: Bool) {
        guard alignment != keyboardAlignment else { return }
        keyboardAlignment = alignment
        alignmentStore.save(alignment)
        updateOneHandedLayout(showsCandidateBar: session.state.showsCandidateBar, animated: animated)
    }

    private func updateOneHandedLayout(showsCandidateBar: Bool, animated: Bool) {
        let containerWidth = view.bounds.width
        if containerWidth >= KeyboardGeometry.minimumOneHandedWidth,
           containerWidth < KeyboardGeometry.minimumWideWidth,
           foldedWidth != containerWidth {
            foldedWidth = containerWidth
            alignmentStore.saveFoldedWidth(containerWidth)
        }
        let oneHanded = KeyboardGeometry.oneHandedLayout(
            alignment: keyboardAlignment,
            inWidth: containerWidth,
            foldedWidth: foldedWidth
        )
        let showsFullWidthDockButtons = oneHanded.supportsAlignment && oneHanded.activeAlignment == .full
        let desiredBarHeight = (showsCandidateBar || showsFullWidthDockButtons) ? barHeight : 0
        let layoutChanged = oneHanded != lastOneHandedLayout
        let buttonsChanged = leftDockButton.isHidden == showsFullWidthDockButtons
        let barHeightChanged = barHeightConstraint?.constant != desiredBarHeight
        guard layoutChanged || buttonsChanged || barHeightChanged else { return }
        lastOneHandedLayout = oneHanded

        barHeightConstraint?.constant = desiredBarHeight
        leftDockButton.isHidden = !showsFullWidthDockButtons
        rightDockButton.isHidden = !showsFullWidthDockButtons
        let barInset: CGFloat = showsFullWidthDockButtons ? Self.barDockInset : 0
        barContentLeftConstraint?.constant = barInset
        barContentRightConstraint?.constant = -barInset

        dockLeftConstraint?.constant = oneHanded.contentMinX
        dockRightConstraint?.constant = -(containerWidth - oneHanded.contentMinX - oneHanded.contentWidth)

        if let gutterMinX = oneHanded.gutterMinX, let gutterWidth = oneHanded.gutterWidth {
            gutterView.alignment = oneHanded.activeAlignment
            gutterView.isHidden = false
            gutterLeftConstraint?.constant = gutterMinX
            gutterRightConstraint?.constant = -(containerWidth - gutterMinX - gutterWidth)
        } else {
            gutterView.isHidden = true
            gutterLeftConstraint?.constant = 0
            gutterRightConstraint?.constant = 0
        }

        if animated {
            UIView.animate(
                withDuration: 0.22,
                delay: 0,
                options: [.curveEaseOut, .beginFromCurrentState]
            ) {
                self.view.layoutIfNeeded()
            }
        }
    }

    private func render() {
        let fieldAutocapitalization: Autocapitalization = switch textDocumentProxy.autocapitalizationType {
        case .some(.none): .none
        case .words: .words
        case .allCharacters: .allCharacters
        default: .sentences
        }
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
        keyboardView.hitTestCharacterWeights = state.characterWeights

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

        keysHeightConstraint?.constant = CGFloat(state.layout.rows) * rowHeight
        updateOneHandedLayout(showsCandidateBar: state.showsCandidateBar, animated: false)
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
