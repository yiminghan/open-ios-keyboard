import KeyboardCore
import UIKit

final class KeyboardViewController: UIInputViewController {
    private static let userWordsKey = "userWords"
    private static let englishID = English().id
    private static let chineseID = SimplifiedChinese().id
    private static let idleChinesePunctuation: [Candidate] = ["，", "。", "？", "！", "、", "：", "；", "……"]
        .enumerated()
        .map { Candidate(id: -($0.offset + 1), text: $0.element) }
    // Extension-local defaults remain writable without Allow Full Access.
    private static let localDefaults = UserDefaults.standard

    private static let barDockButtonWidth: CGFloat = 44
    private static let barDockInset: CGFloat = 56
    private static let targetOuterSideMargin: CGFloat = 6.5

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
    private let keySoundPlayer = KeySoundPlayer()
    private let mechanicalChassisView = MachinedSurfaceView()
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
        keyboardView.onKeyStroke = { [weak self] stroke, key in
            self?.keySoundPlayer.play(stroke, keyClass: KeySoundKeyClass(key))
        }
        keyboardView.globeMenuItems = { [weak self] in
            self?.globeMenuItems ?? []
        }

        keyboardView.onSelectAlternative = { [weak self] alternative in
            guard let self else { return }
            keySoundPlayer.play(.down)
            apply(session.selectAlternative(alternative, contextBefore: contextBefore, at: now))
        }

        candidateBar.onSelect = { [weak self] candidate in
            guard let self else { return }
            keySoundPlayer.play(.down)
            if session.state.candidates.isEmpty && session.state.composition == nil {
                textDocumentProxy.insertText(candidate.text)
                apply(session.contextDidChange(contextBefore))
            } else {
                apply(session.select(candidate, contextBefore: contextBefore, at: now))
            }
        }

        suggestionBar.onSelect = { [weak self] suggestion in
            guard let self else { return }
            keySoundPlayer.play(.down)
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

        mechanicalChassisView.isUserInteractionEnabled = false
        mechanicalChassisView.layer.cornerCurve = .continuous
        mechanicalChassisView.isHidden = true

        dockContainer.translatesAutoresizingMaskIntoConstraints = false
        topBarContainer.translatesAutoresizingMaskIntoConstraints = false
        suggestionBar.translatesAutoresizingMaskIntoConstraints = false
        candidateBar.translatesAutoresizingMaskIntoConstraints = false
        keyboardView.translatesAutoresizingMaskIntoConstraints = false
        leftDockButton.translatesAutoresizingMaskIntoConstraints = false
        rightDockButton.translatesAutoresizingMaskIntoConstraints = false
        gutterView.translatesAutoresizingMaskIntoConstraints = false

        view.clipsToBounds = false
        dockContainer.clipsToBounds = false
        view.addSubview(gutterView)
        view.addSubview(dockContainer)
        dockContainer.addSubview(mechanicalChassisView)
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
            leftDockButton.leftAnchor.constraint(equalTo: topBarContainer.leftAnchor, constant: 8),
            leftDockButton.topAnchor.constraint(equalTo: topBarContainer.topAnchor),
            leftDockButton.bottomAnchor.constraint(equalTo: topBarContainer.bottomAnchor),
            leftDockButton.widthAnchor.constraint(equalToConstant: Self.barDockButtonWidth),
            rightDockButton.rightAnchor.constraint(equalTo: topBarContainer.rightAnchor, constant: -8),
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
        keySoundPlayer.activate()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        keySoundPlayer.deactivate()
        keyboardView.dismissMenu()
        apply(session.endComposition(contextBefore: contextBefore))
    }

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        updateHorizontalEdgeInsets()
        // `needsInputModeSwitchKey` is only reliable once the view is on screen.
        render()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateHorizontalEdgeInsets()
        updateMechanicalChassisFrame()
    }

    private func updateMechanicalChassisFrame() {
        guard let theme = keyboardView.mechanicalTheme else { return }
        let screenWidth = view.window?.windowScene?.screen.bounds.width ?? view.bounds.width
        let isDocked = lastOneHandedLayout?.activeAlignment != .full
        let useSystemShell = !isDocked && (view.safeAreaInsets.bottom > 0 || view.bounds.width < screenWidth)
        mechanicalChassisView.isHidden = useSystemShell
        topBarContainer.overrideUserInterfaceStyle = useSystemShell ? .unspecified : (theme.isLightCase ? .light : .dark)
        guard !useSystemShell else { return }
        mechanicalChassisView.frame = dockContainer.bounds
        mechanicalChassisView.layer.cornerRadius = isDocked || topBarContainer.bounds.height == 0 ? 13 : 26
        mechanicalChassisView.layer.maskedCorners = isDocked
            ? [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
            : [.layerMinXMinYCorner, .layerMaxXMinYCorner]
    }

    private func updateHorizontalEdgeInsets() {
        let hostLeft: CGFloat
        let hostRight: CGFloat
        if let window = view.window {
            let frameInWindow = view.convert(view.bounds, to: window)
            let windowLeft = max(0, frameInWindow.minX)
            let windowRight = max(0, window.bounds.width - frameInWindow.maxX)
            let screenWidth = window.windowScene?.screen.bounds.width ?? window.bounds.width
            let screenDelta = screenWidth - view.bounds.width
            // A small delta between screen and extension width indicates host Liquid Glass side insets (e.g. Duo).
            let shellInset: CGFloat = (screenDelta > 0 && screenDelta <= 32) ? screenDelta / 2 : 0
            hostLeft = max(windowLeft, shellInset)
            hostRight = max(windowRight, shellInset)
        } else {
            hostLeft = 0
            hostRight = 0
        }
        keyboardView.leftEdgeInset = max(0, Self.targetOuterSideMargin - hostLeft)
        keyboardView.rightEdgeInset = max(0, Self.targetOuterSideMargin - hostRight)
    }

    override func textDidChange(_ textInput: (any UITextInput)?) {
        super.textDidChange(textInput)
        syncWithHost()
    }

    private var isCompactHeight: Bool {
        traitCollection.verticalSizeClass == .compact
    }

    private var barHeight: CGFloat {
        if session.activeMode.language.id == Self.chineseID {
            return isCompactHeight ? 32 : 38
        }
        return isCompactHeight ? 36 : 47
    }

    private func rowHeight(forDockedWidth width: CGFloat) -> CGFloat {
        if isCompactHeight { return 42 }
        // Match native 54pt row pitch on ~393–402pt phones and 56pt on wider screens (Duo / Pro Max).
        return width > 0 && width < 430 ? 54 : 56
    }

    private var bottomTrim: CGFloat {
        isCompactHeight ? 3.5 : 5.5
    }

    private var contextBefore: String {
        textDocumentProxy.documentContextBeforeInput ?? ""
    }

    private var now: TimeInterval {
        ProcessInfo.processInfo.systemUptime
    }

    private func handle(_ key: KeyAction) {
        if key == .globe, session.enabledModes.count < 2 {
            advanceToNextInputMode()
            return
        }
        apply(session.press(key, contextBefore: contextBefore, at: now))
    }

    /// With a single input mode a tap already changes keyboards, so there is nothing to list.
    private var globeMenuItems: [KeyMenuItem] {
        guard session.enabledModes.count > 1 else { return [] }
        let modeItems = session.enabledModes.map { mode in
            KeyMenuItem(title: mode.name, isSelected: mode.id == session.activeMode.id) { [weak self] in
                guard let self else { return }
                apply(session.activate(mode.id, contextBefore: contextBefore))
            }
        }
        let nextKeyboard = KeyMenuItem(title: "Next Keyboard", symbolName: "globe", hasSeparatorAbove: true) { [weak self] in
            self?.advanceToNextInputMode()
        }
        return modeItems + [nextKeyboard]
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
        // Without Full Access the app's setting is unreadable, so the sound could never be turned off.
        keySoundPlayer.configure(
            sound: hasFullAccess ? settings.keySound : .off,
            volume: settings.keySoundVolume
        )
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
        let state = session.state
        let showsTopBar = shouldShowTopBar(for: state, allowsAutocorrection: currentAllowsAutocorrection)
        updateOneHandedLayout(showsCandidateBar: showsTopBar, animated: animated)
        updateKeysHeight(for: state)
    }

    private var currentAllowsAutocorrection: Bool {
        textDocumentProxy.autocorrectionType != .no
            && textDocumentProxy.keyboardType != .URL
            && textDocumentProxy.keyboardType != .emailAddress
    }

    private func shouldShowTopBar(for state: InputMethodState, allowsAutocorrection: Bool) -> Bool {
        let reservesPendingAutocompleteBar = autocomplete == nil
            && allowsAutocorrection
            && session.activeMode.language.id == Self.englishID
        return state.showsCandidateBar || reservesPendingAutocompleteBar
    }

    private func updateKeysHeight(for state: InputMethodState) {
        let dockedWidth = lastOneHandedLayout?.contentWidth ?? view.bounds.width
        let pitch = rowHeight(forDockedWidth: dockedWidth)
        keysHeightConstraint?.constant = CGFloat(state.layout.rows) * pitch - bottomTrim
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
        // Keep dock buttons at least 44pt tall even in compact height so they meet HIG touch target minimums.
        let activeBarHeight = showsFullWidthDockButtons ? max(barHeight, 44) : barHeight
        let desiredBarHeight = (showsCandidateBar || showsFullWidthDockButtons) ? activeBarHeight : 0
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
        keyboardView.touchesLeftBezel = oneHanded.activeAlignment != .right
        keyboardView.touchesRightBezel = oneHanded.activeAlignment != .left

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
        let allowsAutocorrection = currentAllowsAutocorrection
        let traits = HostTraits(
            autocapitalization: settings.autocapitalization(forField: fieldAutocapitalization),
            returnKeyType: (textDocumentProxy.returnKeyType ?? .default).core,
            needsGlobeKey: needsInputModeSwitchKey,
            allowsAutocorrection: allowsAutocorrection
        )
        if session.traits != traits {
            session.traits = traits
        }

        let state = session.state
        let mechanicalTheme = settings.mechanicalKeycaps
            ? MechanicalKeyboardTheme.theme(for: settings.keySound)
            : nil
        keyboardView.isCompactHeight = isCompactHeight
        keyboardView.mechanicalTheme = mechanicalTheme
        updateMechanicalChassisAppearance(theme: mechanicalTheme)
        keyboardView.layout = state.layout
        keyboardView.alternatives = state.alternatives
        keyboardView.hitTestCharacterWeights = state.characterWeights
        candidateBar.bottomVisualGap = keyboardView.topEdgeInset

        let showsTopBar = shouldShowTopBar(for: state, allowsAutocorrection: allowsAutocorrection)
        let isChineseMode = session.activeMode.language.id == Self.chineseID

        let composingText = state.composition?.presentation == .bar ? state.composition?.text : nil
        let showsActiveCandidates = composingText != nil || !state.candidates.isEmpty
        if showsActiveCandidates {
            candidateBar.model = CandidateBarView.Model(
                composingText: composingText,
                candidates: state.candidates,
                emphasizesLeadingCandidate: state.composition != nil,
                isSubtle: false
            )
            candidateBar.isHidden = false
        } else if isChineseMode && showsTopBar {
            candidateBar.model = CandidateBarView.Model(
                composingText: nil,
                candidates: Self.idleChinesePunctuation,
                emphasizesLeadingCandidate: false,
                isSubtle: true
            )
            candidateBar.isHidden = false
        } else {
            candidateBar.model = CandidateBarView.Model()
            candidateBar.isHidden = true
        }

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
        suggestionBar.isHidden = !candidateBar.isHidden || !showsTopBar || session.activeMode.language.id != Self.englishID

        updateOneHandedLayout(showsCandidateBar: showsTopBar, animated: false)
        updateKeysHeight(for: state)
        updateMechanicalChassisFrame()
    }

    private func updateMechanicalChassisAppearance(theme: MechanicalKeyboardTheme?) {
        if let theme {
            let metal = theme.caseColor
            mechanicalChassisView.shade([
                metal.lightened(by: 0.13), metal.lightened(by: 0.035), metal.uiColor,
                metal.darkened(by: 0.05), metal.darkened(by: 0.24),
            ], at: [0, 0.018, 0.19, 0.991, 1])
            mechanicalChassisView.layer.borderWidth = 1
            mechanicalChassisView.layer.borderColor = theme.caseRimHighlight.uiColor.cgColor
        } else {
            mechanicalChassisView.isHidden = true
            topBarContainer.overrideUserInterfaceStyle = .unspecified
        }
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
