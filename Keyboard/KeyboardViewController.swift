import KeyboardCore
import UIKit
import UniformTypeIdentifiers

final class KeyboardViewController: UIInputViewController {
    private static let englishID = English().id
    private static let chineseID = SimplifiedChinese().id
    private static let idleChinesePunctuation: [Candidate] = ["，", "。", "？", "！", "、", "：", "；", "……"]
        .enumerated()
        .map { Candidate(id: -($0.offset + 1), text: $0.element) }
    // Extension-local defaults remain writable without Allow Full Access.
    private static let localDefaults = UserDefaults.standard

    private static let barDockButtonWidth: CGFloat = 44
    private static let barDockInset: CGFloat = 56
    private static let contentCenterFromBottom: CGFloat = 21.5
    private static let pasteEdgeInset: CGFloat = 8
    private static let pasteBarGap: CGFloat = 4
    private static let fallbackCompactPasteWidth: CGFloat = 38
    private static let micButtonWidth: CGFloat = 40
    private static let targetOuterSideMargin: CGFloat = 6.5

    private struct PendingRawRevert: Equatable {
        let insertedText: String
        let rawReplacement: String
    }

    private enum EmojiPresentation: Equatable {
        case hidden
        case picker(originModeID: InputModeID)
        case search(originModeID: InputModeID)
    }

    private let sharedDefaults = KeyboardSettings.sharedDefaults()
    private lazy var alignmentStore = KeyboardAlignmentStore(
        sharedDefaults: sharedDefaults,
        localDefaults: Self.localDefaults
    )
    private let emojiRecentsStore = EmojiRecentsStore(defaults: KeyboardViewController.localDefaults)
    private let textEmojiRecentsStore = TextEmojiRecentsStore(defaults: KeyboardViewController.localDefaults)
    private var oneTimeCodeAutoSwitch = OneTimeCodeAutoSwitchTracker(defaults: KeyboardViewController.localDefaults)
    private lazy var pinyinPreferencesStore = PinyinNineKeyPreferenceStore(
        sharedDefaults: sharedDefaults,
        localDefaults: Self.localDefaults,
        onDidPersist: {
            CFNotificationCenterPostNotification(
                CFNotificationCenterGetDarwinNotifyCenter(),
                CFNotificationName(PinyinNineKeyPreferenceStore.didChangeNotificationName as CFString),
                nil,
                nil,
                true
            )
        }
    )
    private lazy var englishUserWordsStore = EnglishUserWordsStore(
        sharedDefaults: sharedDefaults,
        localDefaults: Self.localDefaults,
        onDidPersist: {
            CFNotificationCenterPostNotification(
                CFNotificationCenterGetDarwinNotifyCenter(),
                CFNotificationName(EnglishUserWordsStore.didChangeNotificationName as CFString),
                nil,
                nil,
                true
            )
        }
    )
    private lazy var englishUserLanguageModelStore = EnglishUserLanguageModelStore(
        sharedDefaults: sharedDefaults,
        localDefaults: Self.localDefaults,
        onDidPersist: {
            CFNotificationCenterPostNotification(
                CFNotificationCenterGetDarwinNotifyCenter(),
                CFNotificationName(EnglishUserLanguageModelStore.didChangeNotificationName as CFString),
                nil,
                nil,
                true
            )
        }
    )
    private lazy var spatialOffsetStore = SpatialOffsetStore(
        sharedDefaults: sharedDefaults,
        localDefaults: Self.localDefaults,
        onDidPersist: {
            CFNotificationCenterPostNotification(
                CFNotificationCenterGetDarwinNotifyCenter(),
                CFNotificationName(SpatialOffsetStore.didChangeNotificationName as CFString),
                nil,
                nil,
                true
            )
        }
    )
    private var emojiCatalog: EmojiCatalog?
    private var emojiPresentation: EmojiPresentation = .hidden
    private var searchSession: KeyboardSession?
    private var searchQuery = ""
    private var searchMarkedText = ""

    private var settings = KeyboardSettings()
    private var dictationSettings = DictationSettings()
    private var dictationState = DictationIPCState()
    private var pendingRawRevert: PendingRawRevert?
    private var dictationNotice: (message: String, isError: Bool)?
    private var dictationBannerDismissTask: Task<Void, Never>?
    private var keyboardAlignment: KeyboardAlignment = .full
    private var foldedWidth: CGFloat?
    private var lastOneHandedLayout: OneHandedLayout?
    private var lastPasteButtonPresentation: PasteButtonPresentation = .hidden
    private lazy var session = KeyboardSession(
        registry: InputModeRegistry(languages: [
            English(),
            SimplifiedChinese(preferences: pinyinPreferencesStore),
        ]),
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
    private let emojiSearchBar = EmojiSearchBarView()
    private lazy var labeledPasteControl = makePasteControl(displayMode: .iconAndLabel)
    private lazy var compactPasteControl = makePasteControl(displayMode: .iconOnly)
    private let dictationBarView = DictationBarView()
    private lazy var micBarButton = DictationMicButton { [weak self] in
        self?.handleMicButtonTap()
    }
    private lazy var quickActionButton = QuickActionBarButton { [weak self] in
        self?.openQuickActions()
    }
    private lazy var quickActions = QuickActionController(
        sharedDefaults: sharedDefaults,
        host: QuickActionController.Host(
            hasFullAccess: { [weak self] in self?.hasFullAccess ?? false },
            makeComposerSession: { [unowned self] in makeComposerSession() },
            openApp: { [weak self] in self?.openContainingApp($0) },
            languageID: { [weak self] in self?.session.activeMode.language.id ?? Self.englishID },
            playClick: { [weak self] in self?.keySoundPlayer.play(.down, keyClass: .regular) },
            render: { [weak self] in self?.render() },
            showNotice: { [weak self] in self?.showDictationNotice($0, isError: true) }
        )
    )
    private lazy var emojiKeyboardView: EmojiKeyboardView = {
        let view = EmojiKeyboardView(catalog: emojiCatalog ?? .shared)
        view.isHidden = true
        view.onSelectEmoji = { [weak self] emoji in
            self?.insertEmoji(emoji, refreshPickerRecents: false)
        }
        view.onSelectTextEmoji = { [weak self] textEmoji in
            self?.insertTextEmoji(textEmoji)
        }
        view.onSelectSticker = { [weak self] sticker in
            self?.copyStickerToPasteboard(sticker)
        }
        view.onOpenSearch = { [weak self] in
            self?.enterEmojiSearch()
        }
        view.onDismiss = { [weak self] in
            self?.dismissEmoji()
        }
        view.onBackspace = { [weak self] in
            self?.handleEmojiBackspace()
        }
        return view
    }()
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
    private var labeledPasteCenterYConstraint: NSLayoutConstraint?
    private var compactPasteCenterYConstraint: NSLayoutConstraint?
    private var compactPasteRightConstraint: NSLayoutConstraint?
    private var micButtonRightConstraint: NSLayoutConstraint?
    private var quickActionButtonLeftConstraint: NSLayoutConstraint?
    private var barContentTopConstraint: NSLayoutConstraint?
    private var composerHeightConstraint: NSLayoutConstraint?
    private var gutterLeftConstraint: NSLayoutConstraint?
    private var gutterRightConstraint: NSLayoutConstraint?

    override func viewDidLoad() {
        super.viewDidLoad()

        pasteConfiguration = UIPasteConfiguration(acceptableTypeIdentifiers: [
            UTType.plainText.identifier,
            UTType.utf8PlainText.identifier,
            UTType.text.identifier,
            UTType.url.identifier,
        ])

        keyboardView.onKeyPress = { [weak self] key, touchPoint in
            self?.handle(key, touchPoint: touchPoint)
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
            if let composer = quickActions.composerSession {
                quickActions.applyComposerEdits(composer.selectAlternative(
                    alternative,
                    contextBefore: quickActions.composerContext,
                    at: now
                ))
            } else if case .search = emojiPresentation, let searchSession {
                applySearchEdits(searchSession.selectAlternative(alternative, contextBefore: searchQuery, at: now))
            } else {
                apply(session.selectAlternative(alternative, contextBefore: contextBefore, at: now))
            }
        }

        emojiSearchBar.onBack = { [weak self] in
            self?.returnToEmojiPicker()
        }
        emojiSearchBar.onDone = { [weak self] in
            self?.dismissEmoji()
        }
        emojiSearchBar.onClear = { [weak self] in
            self?.clearEmojiSearch()
        }
        emojiSearchBar.onSelectEmoji = { [weak self] emoji in
            self?.insertEmoji(emoji, refreshPickerRecents: false)
        }
        emojiSearchBar.onSelectCandidate = { [weak self] candidate in
            guard let self, let searchSession else { return }
            keySoundPlayer.play(.down)
            applySearchEdits(searchSession.select(candidate, contextBefore: searchQuery, at: now))
        }
        emojiSearchBar.isHidden = true

        candidateBar.onSelect = { [weak self] candidate in
            guard let self else { return }
            keySoundPlayer.play(.down)
            if let composer = quickActions.composerSession {
                let context = quickActions.composerContext
                let isPunctuation = composer.state.candidates.isEmpty && composer.state.composition == nil
                quickActions.applyComposerEdits(
                    isPunctuation ? [.insert(candidate.text)] : composer.select(candidate, contextBefore: context, at: now)
                )
                return
            }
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
            if let composer = quickActions.composerSession {
                quickActions.applyComposerEdits(composer.selectSuggestion(
                    suggestion,
                    contextBefore: quickActions.composerContext,
                    at: now
                ))
                return
            }
            apply(session.selectSuggestion(suggestion, contextBefore: contextBefore, at: now))
        }
        suggestionBar.onKeepTypedWord = { [weak self] in
            guard let self else { return }
            if let composer = quickActions.composerSession {
                quickActions.applyComposerEdits(composer.keepTypedWord(contextBefore: quickActions.composerContext, at: now))
                return
            }
            apply(session.keepTypedWord(contextBefore: contextBefore, at: now))
        }
        suggestionBar.onPromptTap = { [weak self] in
            self?.performUserWordAction()
        }
        session.onUserWordsDidChange = { [weak self] languageID, userWords in
            guard let self, languageID == Self.englishID else { return }
            autocomplete?.userWords = userWords
            englishUserWordsStore.replaceAll(userWords)
        }

        settings = KeyboardSettings.load(from: sharedDefaults)
        dictationSettings = DictationSettings.load(from: sharedDefaults)
        dictationState = DictationIPC.loadState(from: sharedDefaults)
        keyboardAlignment = alignmentStore.load()
        foldedWidth = alignmentStore.loadFoldedWidth()
        loadAutocomplete()
        loadEmojiCatalog()
        observeSettingsChanges()
        observeDictationChanges()

        dictationBarView.onStop = { [weak self] in
            self?.stopDictationFromKeyboard()
        }
        dictationBarView.onCancel = { [weak self] in
            self?.cancelDictationFromKeyboard()
        }
        dictationBarView.onUseRaw = { [weak self] in
            self?.revertLastCleanupToRaw()
        }
        dictationBarView.onDismissBanner = { [weak self] in
            self?.dismissDictationBanner()
        }
        dictationBarView.onUndoAction = { [weak self] in
            self?.quickActions.undoResult()
        }
        dictationBarView.isHidden = true
        quickActions.reloadSettings(dictation: dictationSettings)
        quickActions.panel.isHidden = true
        quickActions.composerBar.isHidden = true
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(hostWillResignActive),
            name: .NSExtensionHostWillResignActive,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(hostWillResignActive),
            name: .NSExtensionHostDidEnterBackground,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(pasteboardOrHostDidChange),
            name: .NSExtensionHostDidBecomeActive,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(pasteboardOrHostDidChange),
            name: UIPasteboard.changedNotification,
            object: nil
        )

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
        emojiSearchBar.translatesAutoresizingMaskIntoConstraints = false
        dictationBarView.translatesAutoresizingMaskIntoConstraints = false
        micBarButton.translatesAutoresizingMaskIntoConstraints = false
        quickActionButton.translatesAutoresizingMaskIntoConstraints = false
        quickActions.composerBar.translatesAutoresizingMaskIntoConstraints = false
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
        topBarContainer.addSubview(labeledPasteControl)
        topBarContainer.addSubview(compactPasteControl)
        topBarContainer.addSubview(emojiSearchBar)
        topBarContainer.addSubview(leftDockButton)
        topBarContainer.addSubview(rightDockButton)
        topBarContainer.addSubview(micBarButton)
        topBarContainer.addSubview(quickActionButton)
        topBarContainer.addSubview(quickActions.composerBar)
        topBarContainer.addSubview(dictationBarView)
        dockContainer.addSubview(keyboardView)

        let barHeightConstraint = topBarContainer.heightAnchor.constraint(equalToConstant: 0)
        let keysHeightConstraint = keyboardView.heightAnchor.constraint(equalToConstant: 0)
        let dockLeftConstraint = dockContainer.leftAnchor.constraint(equalTo: view.leftAnchor)
        let dockRightConstraint = dockContainer.rightAnchor.constraint(equalTo: view.rightAnchor)
        let barContentLeftConstraint = suggestionBar.leftAnchor.constraint(equalTo: topBarContainer.leftAnchor)
        let barContentRightConstraint = suggestionBar.rightAnchor.constraint(equalTo: topBarContainer.rightAnchor)
        let labeledPasteCenterYConstraint = labeledPasteControl.centerYAnchor.constraint(
            equalTo: topBarContainer.bottomAnchor,
            constant: -Self.contentCenterFromBottom
        )
        let labeledPasteMaxHeightConstraint = labeledPasteControl.heightAnchor.constraint(
            lessThanOrEqualTo: topBarContainer.heightAnchor,
            constant: -4
        )
        let compactPasteCenterYConstraint = compactPasteControl.centerYAnchor.constraint(
            equalTo: topBarContainer.bottomAnchor,
            constant: -Self.contentCenterFromBottom
        )
        let compactPasteMaxHeightConstraint = compactPasteControl.heightAnchor.constraint(
            lessThanOrEqualTo: topBarContainer.heightAnchor,
            constant: -4
        )
        let compactPasteRightConstraint = compactPasteControl.rightAnchor.constraint(
            equalTo: topBarContainer.rightAnchor,
            constant: -Self.pasteEdgeInset
        )
        let micButtonRightConstraint = micBarButton.rightAnchor.constraint(equalTo: topBarContainer.rightAnchor, constant: -6)
        let quickActionButtonLeftConstraint = quickActionButton.leftAnchor.constraint(
            equalTo: topBarContainer.leftAnchor,
            constant: 6
        )
        let barContentTopConstraint = suggestionBar.topAnchor.constraint(equalTo: topBarContainer.topAnchor)
        let composerHeightConstraint = quickActions.composerBar.heightAnchor.constraint(equalToConstant: 0)
        let gutterLeftConstraint = gutterView.leftAnchor.constraint(equalTo: view.leftAnchor)
        let gutterRightConstraint = gutterView.rightAnchor.constraint(equalTo: view.rightAnchor)
        // Below .required to avoid conflicts while iOS sizes the keyboard.
        barHeightConstraint.priority = .required - 1
        keysHeightConstraint.priority = .required - 1
        dockLeftConstraint.priority = .required - 1
        dockRightConstraint.priority = .required - 1
        barContentLeftConstraint.priority = .required - 1
        barContentRightConstraint.priority = .required - 1
        labeledPasteCenterYConstraint.priority = .required - 1
        labeledPasteMaxHeightConstraint.priority = .required - 1
        compactPasteCenterYConstraint.priority = .required - 1
        compactPasteMaxHeightConstraint.priority = .required - 1
        compactPasteRightConstraint.priority = .required - 1
        micButtonRightConstraint.priority = .required - 1
        quickActionButtonLeftConstraint.priority = .required - 1
        barContentTopConstraint.priority = .required - 1
        composerHeightConstraint.priority = .required - 1
        gutterLeftConstraint.priority = .required - 1
        gutterRightConstraint.priority = .required - 1
        self.barHeightConstraint = barHeightConstraint
        self.keysHeightConstraint = keysHeightConstraint
        self.dockLeftConstraint = dockLeftConstraint
        self.dockRightConstraint = dockRightConstraint
        self.barContentLeftConstraint = barContentLeftConstraint
        self.barContentRightConstraint = barContentRightConstraint
        self.labeledPasteCenterYConstraint = labeledPasteCenterYConstraint
        self.compactPasteCenterYConstraint = compactPasteCenterYConstraint
        self.compactPasteRightConstraint = compactPasteRightConstraint
        self.micButtonRightConstraint = micButtonRightConstraint
        self.quickActionButtonLeftConstraint = quickActionButtonLeftConstraint
        self.barContentTopConstraint = barContentTopConstraint
        self.composerHeightConstraint = composerHeightConstraint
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
            barContentTopConstraint,
            suggestionBar.bottomAnchor.constraint(equalTo: topBarContainer.bottomAnchor),
            candidateBar.leftAnchor.constraint(equalTo: suggestionBar.leftAnchor),
            candidateBar.rightAnchor.constraint(equalTo: suggestionBar.rightAnchor),
            candidateBar.topAnchor.constraint(equalTo: suggestionBar.topAnchor),
            candidateBar.bottomAnchor.constraint(equalTo: suggestionBar.bottomAnchor),
            labeledPasteControl.centerXAnchor.constraint(equalTo: topBarContainer.centerXAnchor),
            labeledPasteCenterYConstraint,
            labeledPasteMaxHeightConstraint,
            compactPasteRightConstraint,
            compactPasteCenterYConstraint,
            compactPasteMaxHeightConstraint,
            emojiSearchBar.leftAnchor.constraint(equalTo: topBarContainer.leftAnchor),
            emojiSearchBar.rightAnchor.constraint(equalTo: topBarContainer.rightAnchor),
            emojiSearchBar.topAnchor.constraint(equalTo: topBarContainer.topAnchor),
            emojiSearchBar.bottomAnchor.constraint(equalTo: topBarContainer.bottomAnchor),
            leftDockButton.leftAnchor.constraint(equalTo: topBarContainer.leftAnchor, constant: 8),
            leftDockButton.topAnchor.constraint(equalTo: topBarContainer.topAnchor),
            leftDockButton.bottomAnchor.constraint(equalTo: topBarContainer.bottomAnchor),
            leftDockButton.widthAnchor.constraint(equalToConstant: Self.barDockButtonWidth),
            rightDockButton.rightAnchor.constraint(equalTo: topBarContainer.rightAnchor, constant: -8),
            rightDockButton.topAnchor.constraint(equalTo: topBarContainer.topAnchor),
            rightDockButton.bottomAnchor.constraint(equalTo: topBarContainer.bottomAnchor),
            rightDockButton.widthAnchor.constraint(equalToConstant: Self.barDockButtonWidth),
            micButtonRightConstraint,
            micBarButton.topAnchor.constraint(equalTo: topBarContainer.topAnchor),
            micBarButton.bottomAnchor.constraint(equalTo: topBarContainer.bottomAnchor),
            micBarButton.widthAnchor.constraint(equalToConstant: Self.micButtonWidth),
            quickActionButtonLeftConstraint,
            quickActionButton.topAnchor.constraint(equalTo: topBarContainer.topAnchor),
            quickActionButton.bottomAnchor.constraint(equalTo: topBarContainer.bottomAnchor),
            quickActionButton.widthAnchor.constraint(equalToConstant: Self.micButtonWidth),
            quickActions.composerBar.leftAnchor.constraint(equalTo: topBarContainer.leftAnchor),
            quickActions.composerBar.rightAnchor.constraint(equalTo: topBarContainer.rightAnchor),
            quickActions.composerBar.topAnchor.constraint(equalTo: topBarContainer.topAnchor),
            composerHeightConstraint,
            dictationBarView.leftAnchor.constraint(equalTo: topBarContainer.leftAnchor),
            dictationBarView.rightAnchor.constraint(equalTo: topBarContainer.rightAnchor),
            dictationBarView.topAnchor.constraint(equalTo: topBarContainer.topAnchor),
            dictationBarView.bottomAnchor.constraint(equalTo: topBarContainer.bottomAnchor),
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
        NotificationCenter.default.removeObserver(self)
        CFNotificationCenterRemoveObserver(
            CFNotificationCenterGetDarwinNotifyCenter(),
            Unmanaged.passUnretained(self).toOpaque(),
            CFNotificationName(KeyboardSettings.didChangeNotificationName as CFString),
            nil
        )
        CFNotificationCenterRemoveObserver(
            CFNotificationCenterGetDarwinNotifyCenter(),
            Unmanaged.passUnretained(self).toOpaque(),
            CFNotificationName(DictationIPC.stateDidChangeNotificationName as CFString),
            nil
        )
    }

    @objc private func hostWillResignActive() {
        keyboardView.cancelTrackedTouches()
        if emojiKeyboardView.superview != nil {
            emojiKeyboardView.stopRepeatingActions()
        }
    }

    @objc private func pasteboardOrHostDidChange() {
        render()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        syncWithHost()
        syncDictationState()
        keySoundPlayer.activate()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        autoSwitchForOneTimeCodeIfNeeded()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        keySoundPlayer.deactivate()
        keyboardView.cancelTrackedTouches()
        quickActions.keyboardWillDisappear()
        if emojiPresentation != .hidden {
            emojiKeyboardView.stopRepeatingActions()
            emojiPresentation = .hidden
            searchSession = nil
            searchQuery = ""
            searchMarkedText = ""
            emojiKeyboardView.isHidden = true
            emojiSearchBar.isHidden = true
        }
        apply(session.endComposition(contextBefore: contextBefore))
        englishUserLanguageModelStore.flush()
        spatialOffsetStore.flush()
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
        let uiStyle: UIUserInterfaceStyle = useSystemShell ? .unspecified : (theme.isLightCase ? .light : .dark)
        topBarContainer.overrideUserInterfaceStyle = uiStyle
        if emojiKeyboardView.superview != nil {
            emojiKeyboardView.overrideUserInterfaceStyle = uiStyle
        }
        quickActions.panel.overrideUserInterfaceStyle = uiStyle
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
        autoSwitchForOneTimeCodeIfNeeded()
    }

    override func canPaste(_ itemProviders: [NSItemProvider]) -> Bool {
        itemProviders.contains { provider in
            provider.canLoadObject(ofClass: NSString.self)
                || provider.canLoadObject(ofClass: NSURL.self)
                || provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier)
                || provider.hasItemConformingToTypeIdentifier(UTType.text.identifier)
                || provider.hasItemConformingToTypeIdentifier(UTType.url.identifier)
        }
    }

    override func paste(itemProviders: [NSItemProvider]) {
        for provider in itemProviders {
            if provider.canLoadObject(ofClass: NSString.self) {
                _ = provider.loadObject(ofClass: NSString.self) { [weak self] object, _ in
                    guard let text = object as? String, !text.isEmpty else { return }
                    Task { @MainActor [weak self] in
                        self?.insertPastedText(text)
                    }
                }
                return
            }
            if provider.canLoadObject(ofClass: NSURL.self) {
                _ = provider.loadObject(ofClass: NSURL.self) { [weak self] object, _ in
                    guard let url = object as? URL, !url.absoluteString.isEmpty else { return }
                    let text = url.absoluteString
                    Task { @MainActor [weak self] in
                        self?.insertPastedText(text)
                    }
                }
                return
            }
            if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                provider.loadItem(forTypeIdentifier: UTType.plainText.identifier, options: nil) { [weak self] item, _ in
                    let text: String? = switch item {
                    case let string as String: string
                    case let data as Data: String(data: data, encoding: .utf8)
                    case let url as URL: url.absoluteString
                    default: nil
                    }
                    guard let text, !text.isEmpty else { return }
                    Task { @MainActor [weak self] in
                        self?.insertPastedText(text)
                    }
                }
                return
            }
        }
    }

    private func makePasteControl(displayMode: UIPasteControl.DisplayMode) -> UIPasteControl {
        let config = UIPasteControl.Configuration()
        config.displayMode = displayMode
        config.cornerStyle = .capsule
        config.baseBackgroundColor = .secondarySystemBackground
        config.baseForegroundColor = .label
        let control = UIPasteControl(configuration: config)
        control.target = self
        control.isHidden = true
        control.translatesAutoresizingMaskIntoConstraints = false
        control.setContentHuggingPriority(.required, for: .horizontal)
        control.setContentCompressionResistancePriority(.required, for: .horizontal)
        return control
    }

    private var hasPasteableClipboard: Bool {
        guard hasFullAccess else { return false }
        let pasteboard = UIPasteboard.general
        return pasteboard.hasStrings || pasteboard.hasURLs
    }

    @MainActor
    private func insertPastedText(_ text: String) {
        guard !text.isEmpty else { return }
        keySoundPlayer.play(.down, keyClass: .regular)
        if session.state.composition != nil {
            apply(session.endComposition(contextBefore: contextBefore))
        }
        textDocumentProxy.insertText(text)
        apply(session.contextDidChange(contextBefore))
    }

    private func autoSwitchForOneTimeCodeIfNeeded() {
        guard view.window != nil, emojiPresentation == .hidden, !quickActions.flow.isActive else { return }
        // Missing for a moment while a text field goes away, which crashes `textDocumentProxy.documentIdentifier`.
        guard let documentIdentifier = (textDocumentProxy as AnyObject).documentIdentifierIfAny ?? nil else { return }
        let isOneTimeCode = textDocumentProxy.textContentType == .oneTimeCode
        guard oneTimeCodeAutoSwitch.shouldAutoSwitch(
            isEnabled: settings.autoSwitchForOneTimeCode,
            isOneTimeCodeField: isOneTimeCode,
            documentIdentifier: documentIdentifier as UUID
        ) else {
            return
        }
        DispatchQueue.main.async { [weak self] in
            self?.advanceToNextInputMode()
        }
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

    private func handle(_ key: KeyAction, touchPoint: TouchPoint? = nil) {
        if pendingRawRevert != nil || dictationNotice != nil {
            dismissDictationBanner()
        }
        quickActions.dismissResult()
        if let composer = quickActions.composerSession {
            handleComposerKey(key, in: composer, touchPoint: touchPoint)
            return
        }
        if case .search = emojiPresentation {
            handleEmojiSearchKey(key, touchPoint: touchPoint)
            return
        }
        if key == .emoji {
            openEmojiPicker()
            return
        }
        if key == .globe, session.enabledModes.count < 2 {
            advanceToNextInputMode()
            return
        }
        apply(session.press(key, contextBefore: contextBefore, at: now, touchPoint: touchPoint))
    }

    /// With a single input mode a tap already changes keyboards, so there is nothing to list.
    private var globeMenuItems: [KeyMenuItem] {
        if let composer = quickActions.composerSession {
            guard composer.enabledModes.count > 1 else { return [] }
            return composer.enabledModes.map { mode in
                KeyMenuItem(title: mode.name, isSelected: mode.id == composer.activeMode.id) { [weak self] in
                    guard let self, let composer = quickActions.composerSession else { return }
                    quickActions.applyComposerEdits(composer.activate(mode.id, contextBefore: quickActions.composerContext))
                }
            }
        }
        if case .search = emojiPresentation, let searchSession {
            guard searchSession.enabledModes.count > 1 else { return [] }
            return searchSession.enabledModes.map { mode in
                KeyMenuItem(title: mode.name, isSelected: mode.id == searchSession.activeMode.id) { [weak self] in
                    guard let self, let searchSession = self.searchSession else { return }
                    self.applySearchEdits(searchSession.activate(mode.id, contextBefore: self.searchQuery))
                }
            }
        }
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

    // MARK: - Quick Actions

    private var canShowQuickActions: Bool {
        quickActions.isEnabled && !isSecureField
    }

    private func openQuickActions() {
        keyboardView.cancelTrackedTouches()
        dismissDictationBanner()
        apply(session.endComposition(contextBefore: contextBefore))
        quickActions.open()
    }

    /// Types into the command line with the same keyboards, without teaching them from commands.
    private func makeComposerSession() -> KeyboardSession {
        let composer = KeyboardSession(
            registry: session.registry,
            preferences: InMemoryInputModePreferences(
                enabledModeIDs: session.enabledModes.map(\.id),
                activeModeID: session.activeMode.id
            ),
            traits: HostTraits(
                autocapitalization: settings.autocapitalization(forField: .sentences),
                returnKeyType: .go,
                needsGlobeKey: false,
                allowsAutocorrection: true,
                showsNextWordPredictions: settings.predictiveText,
                allowsPersonalizedLearning: false,
                keyboardAlignment: session.traits.keyboardAlignment
            )
        )
        composer.setAutocomplete(autocomplete, forLanguage: Self.englishID)
        return composer
    }

    private func handleComposerKey(_ key: KeyAction, in composer: KeyboardSession, touchPoint: TouchPoint?) {
        if key == .emoji { return }
        if key == .globe, composer.enabledModes.count < 2 { return }
        quickActions.applyComposerEdits(
            composer.press(key, contextBefore: quickActions.composerContext, at: now, touchPoint: touchPoint)
        )
    }

    private func ensureQuickActionPanelMounted() {
        let panel = quickActions.panel
        guard panel.superview == nil else { return }
        panel.translatesAutoresizingMaskIntoConstraints = false
        dockContainer.addSubview(panel)
        NSLayoutConstraint.activate([
            panel.leftAnchor.constraint(equalTo: dockContainer.leftAnchor),
            panel.rightAnchor.constraint(equalTo: dockContainer.rightAnchor),
            panel.topAnchor.constraint(equalTo: dockContainer.topAnchor),
            panel.bottomAnchor.constraint(equalTo: dockContainer.bottomAnchor),
        ])
    }

    private func renderQuickActionPanel(animatedOneHanded: Bool) {
        ensureQuickActionPanelMounted()
        topBarContainer.isHidden = true
        keyboardView.isHidden = true
        dictationBarView.mode = .hidden
        quickActions.panel.isHidden = false
        updateOneHandedLayout(
            showsCandidateBar: true,
            overrideBarHeight: max(barHeight, isCompactHeight ? 36 : 47),
            allowsFullWidthDockButtons: false,
            animated: animatedOneHanded
        )
        updateKeysHeight(for: session.state)
        updateMechanicalChassisFrame()
    }

    private func renderQuickActionComposer(_ composer: KeyboardSession, animatedOneHanded: Bool) {
        let state = composer.state
        topBarContainer.isHidden = false
        keyboardView.isHidden = false
        quickActions.composerBar.isHidden = false
        dictationBarView.mode = .hidden
        labeledPasteControl.isHidden = true
        compactPasteControl.isHidden = true

        keyboardView.layout = state.layout
        keyboardView.alternatives = state.alternatives
        keyboardView.hitTestCharacterWeights = state.characterWeights
        keyboardView.hitTestSpaceWeight = state.spaceWeight
        updateBars(for: state, languageID: composer.activeMode.language.id, showsIdlePunctuation: true)
        // Learning a word is for text the user keeps, not for commands.
        suggestionBar.prompt = nil
        suggestionBar.isHidden = !candidateBar.isHidden

        let composerHeight = QuickActionComposerView.preferredHeight(compact: isCompactHeight)
        let suggestionHeight: CGFloat = composer.activeMode.language.id == Self.chineseID
            ? (isCompactHeight ? 32 : 38)
            : (isCompactHeight ? 32 : 43)
        composerHeightConstraint?.constant = composerHeight
        barContentTopConstraint?.constant = composerHeight
        updateOneHandedLayout(
            showsCandidateBar: true,
            overrideBarHeight: composerHeight + suggestionHeight,
            allowsFullWidthDockButtons: false,
            animated: animatedOneHanded
        )
        updateKeysHeight(for: state)
        updateMechanicalChassisFrame()
    }

    private func loadEmojiCatalog() {
        Task { [weak self] in
            let catalog = await Task.detached(priority: .utility) { EmojiCatalog.shared }.value
            guard let self else { return }
            self.emojiCatalog = catalog
        }
    }

    private func ensureEmojiKeyboardMounted() {
        guard emojiKeyboardView.superview == nil else { return }
        emojiKeyboardView.translatesAutoresizingMaskIntoConstraints = false
        dockContainer.addSubview(emojiKeyboardView)
        NSLayoutConstraint.activate([
            emojiKeyboardView.leftAnchor.constraint(equalTo: dockContainer.leftAnchor),
            emojiKeyboardView.rightAnchor.constraint(equalTo: dockContainer.rightAnchor),
            emojiKeyboardView.topAnchor.constraint(equalTo: dockContainer.topAnchor),
            emojiKeyboardView.bottomAnchor.constraint(equalTo: dockContainer.bottomAnchor),
        ])
    }

    private func openEmojiPicker() {
        keyboardView.cancelTrackedTouches()
        apply(session.endComposition(contextBefore: contextBefore))
        ensureEmojiKeyboardMounted()
        emojiPresentation = .picker(originModeID: session.activeMode.id)
        searchSession = nil
        searchQuery = ""
        searchMarkedText = ""
        emojiKeyboardView.recentEmojis = emojiRecentsStore.load()
        emojiKeyboardView.recentTextEmojis = textEmojiRecentsStore.load()
        emojiKeyboardView.resetToStart()
        render()
    }

    private func enterEmojiSearch() {
        let originModeID: InputModeID = switch emojiPresentation {
        case .picker(let id), .search(let id): id
        case .hidden: session.activeMode.id
        }
        emojiKeyboardView.stopRepeatingActions()
        let searchTraits = HostTraits(
            autocapitalization: .none,
            returnKeyType: .search,
            needsGlobeKey: false,
            allowsAutocorrection: false
        )
        let newSearchSession = KeyboardSession(
            registry: session.registry,
            preferences: InMemoryInputModePreferences(
                enabledModeIDs: session.enabledModes.map(\.id),
                activeModeID: session.activeMode.id
            ),
            traits: searchTraits
        )
        newSearchSession.contextDidChange("")
        searchSession = newSearchSession
        searchQuery = ""
        searchMarkedText = ""
        emojiPresentation = .search(originModeID: originModeID)
        render()
    }

    private func returnToEmojiPicker() {
        let originModeID: InputModeID = switch emojiPresentation {
        case .picker(let id), .search(let id): id
        case .hidden: session.activeMode.id
        }
        keyboardView.cancelTrackedTouches()
        searchSession = nil
        searchQuery = ""
        searchMarkedText = ""
        ensureEmojiKeyboardMounted()
        emojiPresentation = .picker(originModeID: originModeID)
        emojiKeyboardView.recentEmojis = emojiRecentsStore.load()
        render()
    }

    private func dismissEmoji() {
        keyboardView.cancelTrackedTouches()
        emojiKeyboardView.stopRepeatingActions()
        searchSession = nil
        searchQuery = ""
        searchMarkedText = ""
        emojiPresentation = .hidden
        render()
    }

    private func clearEmojiSearch() {
        guard let searchSession else { return }
        keySoundPlayer.play(.down, keyClass: .backspace)
        _ = searchSession.endComposition(contextBefore: searchQuery)
        searchQuery = ""
        searchMarkedText = ""
        searchSession.contextDidChange("")
        render()
    }

    private func handleEmojiBackspace() {
        keySoundPlayer.play(.down, keyClass: .backspace)
        textDocumentProxy.deleteBackward()
        apply(session.contextDidChange(contextBefore))
    }

    private func insertEmoji(_ emoji: String, refreshPickerRecents: Bool) {
        keySoundPlayer.play(.down, keyClass: .regular)
        textDocumentProxy.insertText(emoji)
        let updatedRecents = emojiRecentsStore.record(emoji)
        if refreshPickerRecents {
            emojiKeyboardView.recentEmojis = updatedRecents
        }
        apply(session.contextDidChange(contextBefore))
    }

    private func insertTextEmoji(_ textEmoji: String) {
        keySoundPlayer.play(.down, keyClass: .regular)
        textDocumentProxy.insertText(textEmoji)
        _ = textEmojiRecentsStore.record(textEmoji)
        apply(session.contextDidChange(contextBefore))
    }

    private func copyStickerToPasteboard(_ sticker: StickerItem) {
        keySoundPlayer.play(.down, keyClass: .regular)
        let isChinese = session.activeMode.language.id == Self.chineseID
        guard hasFullAccess else {
            emojiKeyboardView.showStickerToast(
                isChinese ? "请在设置中开启完全访问以复制贴纸" : "Enable Allow Full Access in Settings to copy stickers"
            )
            return
        }
        guard let pngData = StickerRenderer.shared.pasteboardPNGData(for: sticker) else {
            emojiKeyboardView.showStickerToast(
                isChinese ? "贴纸复制失败" : "Could not copy sticker"
            )
            return
        }
        UIPasteboard.general.setData(pngData, forPasteboardType: UTType.png.identifier)
        emojiKeyboardView.showStickerToast(
            isChinese ? "已复制！点击输入框粘贴" : "Copied! Tap text field → Paste"
        )
    }

    private func handleEmojiSearchKey(_ key: KeyAction, touchPoint: TouchPoint? = nil) {
        guard let searchSession else { return }
        if key == .emoji {
            returnToEmojiPicker()
            return
        }
        if key == .globe {
            guard searchSession.enabledModes.count > 1 else { return }
            applySearchEdits(searchSession.press(.globe, contextBefore: searchQuery, at: now))
            return
        }
        if key == .return, searchSession.state.composition == nil {
            return
        }
        applySearchEdits(searchSession.press(key, contextBefore: searchQuery, at: now, touchPoint: touchPoint))
    }

    private func applySearchEdits(_ edits: [TextEdit]) {
        for edit in edits {
            switch edit {
            case .insert(let text):
                let sanitized = text.replacingOccurrences(of: "\n", with: "")
                searchQuery += sanitized
            case .deleteBackward:
                if !searchQuery.isEmpty {
                    searchQuery.removeLast()
                }
            case .setMarkedText(let text):
                searchMarkedText = text
            }
        }
        render()
    }

    private func currentEmojiSearchResults(originModeID: InputModeID, activeModeID: InputModeID) -> [String] {
        let catalog = emojiCatalog ?? .shared
        let trimmedQuery = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedMarked = searchMarkedText.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedQuery.isEmpty && trimmedMarked.isEmpty {
            let recents = emojiRecentsStore.load()
            return recents.isEmpty ? EmojiCatalog.defaultPopularEmojis : recents
        }

        var searchLanguages: [String] = []
        let candidateLanguages = EmojiCatalog.searchLanguageIDs(for: originModeID.language)
            + EmojiCatalog.searchLanguageIDs(for: activeModeID.language)
        for id in candidateLanguages where !searchLanguages.contains(id) {
            searchLanguages.append(id)
        }

        if !trimmedMarked.isEmpty, let searchSession {
            let candidateTexts = searchSession.state.candidates.prefix(5).map(\.text)
            let strippedMarked = trimmedMarked.replacingOccurrences(of: "'", with: "")
            if let firstCandidate = candidateTexts.first {
                let primary = trimmedQuery + firstCandidate
                var extras = candidateTexts.dropFirst().map { trimmedQuery + $0 }
                extras.append(trimmedQuery + strippedMarked)
                if !trimmedQuery.isEmpty {
                    extras.append(trimmedQuery)
                }
                return catalog.search(primary, languageIDs: searchLanguages, extraQueries: extras)
            }
            return catalog.search(trimmedQuery + strippedMarked, languageIDs: searchLanguages)
        }

        return catalog.search(trimmedQuery, languageIDs: searchLanguages)
    }

    private func loadAutocomplete() {
        Task { [weak self] in
            var autocomplete = await Task.detached(priority: .userInitiated) { Autocomplete.english }.value
            guard let self else { return }
            autocomplete.userWords = englishUserWordsStore.allWords
            autocomplete.autoCapitalizesWords = settings.allowsWordAutoCapitalization
            autocomplete.userLanguageModel = settings.personalizedLearning ? englishUserLanguageModelStore : nil
            autocomplete.spatialOffsets = settings.personalizedLearning ? spatialOffsetStore : nil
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

    private func observeDictationChanges() {
        CFNotificationCenterAddObserver(
            CFNotificationCenterGetDarwinNotifyCenter(),
            Unmanaged.passUnretained(self).toOpaque(),
            Self.dictationStateDidChangeCallback,
            DictationIPC.stateDidChangeNotificationName as CFString,
            nil,
            .deliverImmediately
        )
    }

    private static let dictationStateDidChangeCallback: CFNotificationCallback = { _, observer, _, _, _ in
        guard let observer else { return }
        let controller = Unmanaged<KeyboardViewController>.fromOpaque(observer).takeUnretainedValue()
        Task { @MainActor [weak controller] in
            controller?.syncDictationState()
        }
    }

    private var isSecureField: Bool {
        textDocumentProxy.isSecureTextEntry == true
            || textDocumentProxy.textContentType == .password
            || textDocumentProxy.textContentType == .newPassword
    }

    private var canShowDictationMic: Bool {
        dictationSettings.isEnabled && !isSecureField
    }

    private var currentDictationBarMode: DictationBarView.Mode {
        let now = Date().timeIntervalSince1970
        if let result = quickActions.result {
            return .actionResult(message: result.message, isError: result.isError, canUndo: result.undo != nil)
        }
        // A recording made for a Quick Action belongs to its panel.
        let isFresh = (now - dictationState.updatedAt) < 120 && dictationState.purpose == .dictation
        if isFresh {
            switch dictationState.phase {
            case .listening:
                return .listening(
                    partialText: dictationState.partialTranscript,
                    audioLevel: dictationState.audioLevel
                )
            case .transcribing:
                return .processing(status: "Transcribing…")
            case .cleaningUp:
                return .processing(status: "Polishing…")
            case .error:
                if let msg = dictationState.errorMessage, !msg.isEmpty, (now - dictationState.updatedAt) < 12 {
                    return .notice(message: msg, isError: true)
                }
            case .idle, .ready:
                break
            }
        }
        if let notice = dictationNotice {
            return .notice(message: notice.message, isError: notice.isError)
        }
        if pendingRawRevert != nil {
            return .revertCleanup
        }
        return .hidden
    }

    private func handleMicButtonTap() {
        keySoundPlayer.play(.down, keyClass: .regular)
        dismissDictationBanner()

        guard hasFullAccess else {
            showDictationNotice("Allow Full Access in Settings for Voice Dictation", isError: true)
            return
        }

        dictationState = DictationIPC.loadState(from: sharedDefaults).expiringAbandonedSession()
        if dictationState.phase == .listening, dictationState.purpose == .dictation {
            stopDictationFromKeyboard()
            return
        }

        let langID = session.activeMode.language.id
        if dictationState.isReadyForInPlaceDictation() {
            DictationIPC.sendCommand(.start, keyboardLanguageID: langID, to: sharedDefaults)
            dictationState.phase = .listening
            dictationState.purpose = .dictation
            dictationState.partialTranscript = ""
            dictationState.updatedAt = Date().timeIntervalSince1970
            render()
            return
        }

        if let url = DictationDeepLink.url(languageID: langID) {
            openContainingApp(url)
        }
    }

    private func stopDictationFromKeyboard() {
        keySoundPlayer.play(.down, keyClass: .regular)
        DictationIPC.sendCommand(.stop, to: sharedDefaults)
        dictationState.phase = .transcribing
        dictationState.updatedAt = Date().timeIntervalSince1970
        render()
    }

    private func cancelDictationFromKeyboard() {
        keySoundPlayer.play(.down, keyClass: .backspace)
        DictationIPC.sendCommand(.cancel, to: sharedDefaults)
        dictationState.phase = .idle
        dictationState.partialTranscript = ""
        dictationState.updatedAt = Date().timeIntervalSince1970
        render()
    }

    private func syncDictationState() {
        dictationSettings = DictationSettings.load(from: sharedDefaults)
        let latest = DictationIPC.loadState(from: sharedDefaults)
        dictationState = latest

        // An action's words are never typed into the host app.
        guard latest.purpose == .dictation else {
            quickActions.recordingDidChange(latest)
            render()
            return
        }

        let now = Date().timeIntervalSince1970
        if latest.phase == .ready,
           !latest.transcriptID.isEmpty,
           !latest.finalTranscript.isEmpty,
           (now - latest.updatedAt) < 120,
           DictationIPC.lastConsumedTranscriptID(from: sharedDefaults) != latest.transcriptID {
            DictationIPC.markTranscriptConsumed(latest.transcriptID, in: sharedDefaults)
            insertDictatedTranscript(latest)
        }

        render()
    }

    private func insertDictatedTranscript(_ state: DictationIPCState) {
        apply(session.endComposition(contextBefore: contextBefore))
        let before = contextBefore
        let needsLeadingSpace = shouldPrependSpace(before: before, inserting: state.finalTranscript)
        let textToInsert = needsLeadingSpace ? " " + state.finalTranscript : state.finalTranscript
        textDocumentProxy.insertText(textToInsert)
        apply(session.contextDidChange(contextBefore))

        if !state.rawTranscript.isEmpty, state.rawTranscript != state.finalTranscript {
            let rawReplacement = needsLeadingSpace ? " " + state.rawTranscript : state.rawTranscript
            pendingRawRevert = PendingRawRevert(
                insertedText: textToInsert,
                rawReplacement: rawReplacement
            )
            scheduleDictationBannerDismiss(afterSeconds: 7)
        }
    }

    private func revertLastCleanupToRaw() {
        guard let pending = pendingRawRevert else { return }
        keySoundPlayer.play(.down, keyClass: .regular)
        for _ in pending.insertedText {
            textDocumentProxy.deleteBackward()
        }
        textDocumentProxy.insertText(pending.rawReplacement)
        apply(session.contextDidChange(contextBefore))
        dismissDictationBanner()
    }

    private func showDictationNotice(_ message: String, isError: Bool) {
        dictationNotice = (message, isError)
        render()
        scheduleDictationBannerDismiss(afterSeconds: 4)
    }

    private func dismissDictationBanner() {
        dictationBannerDismissTask?.cancel()
        dictationBannerDismissTask = nil
        pendingRawRevert = nil
        dictationNotice = nil
        quickActions.dismissResult()
        render()
    }

    private func scheduleDictationBannerDismiss(afterSeconds seconds: TimeInterval) {
        dictationBannerDismissTask?.cancel()
        dictationBannerDismissTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            await MainActor.run {
                self?.dismissDictationBanner()
            }
        }
    }

    private func shouldPrependSpace(before: String, inserting text: String) -> Bool {
        guard let last = before.unicodeScalars.last, let first = text.unicodeScalars.first else {
            return false
        }
        let isBeforeASCIIWordOrPunct = last.isASCII && (CharacterSet.alphanumerics.contains(last) || ".!?,;:".unicodeScalars.contains(last))
        let isInsertingASCIIWord = first.isASCII && CharacterSet.alphanumerics.contains(first)
        return isBeforeASCIIWordOrPunct && isInsertingASCIIWord
    }

    private func openContainingApp(_ url: URL) {
        var responder: UIResponder? = self
        while let current = responder {
            // Check specifically for UIApplication: UIScene precedes it in the responder chain and
            // shares the `openURL:options:completionHandler:` selector, but expects
            // UIScene.OpenExternalURLOptions instead of an NSDictionary.
            if current is UIApplication {
                let opener = current as AnyObject
                opener.openURL?(url, options: [:], completionHandler: nil)
                return
            }
            responder = current.next
        }
        if let scene = view.window?.windowScene {
            scene.open(url, options: nil, completionHandler: nil)
        }
    }

    private func performUserWordAction() {
        guard var autocomplete, let action = session.state.wordSuggestions?.userWordAction else { return }
        switch action {
        case .add(let word): autocomplete.addUserWord(word)
        case .remove(let word): autocomplete.removeUserWord(word)
        }
        englishUserWordsStore.replaceAll(autocomplete.userWords)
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
        dictationSettings = DictationSettings.load(from: sharedDefaults)
        quickActions.reloadSettings(dictation: dictationSettings)
        // Without Full Access the app's setting is unreadable, so the sound could never be turned off.
        keySoundPlayer.configure(
            sound: hasFullAccess ? settings.keySound : .off,
            volume: settings.keySoundVolume
        )
        if let syncedAlignment = alignmentStore.syncFromShared() {
            keyboardAlignment = syncedAlignment
        }
        pinyinPreferencesStore.syncFromShared()
        let userWordsSynced = englishUserWordsStore.syncFromShared()
        let userLMSynced = englishUserLanguageModelStore.syncFromShared()
        let spatialSynced = spatialOffsetStore.syncFromShared()
        let desiredUserLM: EnglishUserLanguageModelStore? = settings.personalizedLearning
            ? englishUserLanguageModelStore : nil
        let desiredSpatialOffsets: SpatialOffsetStore? = settings.personalizedLearning
            ? spatialOffsetStore : nil
        if var autocomplete,
           autocomplete.autoCapitalizesWords != settings.allowsWordAutoCapitalization
            || userWordsSynced
            || userLMSynced
            || spatialSynced
            || (autocomplete.userLanguageModel != nil) != (desiredUserLM != nil)
            || (autocomplete.spatialOffsets != nil) != (desiredSpatialOffsets != nil) {
            autocomplete.autoCapitalizesWords = settings.allowsWordAutoCapitalization
            autocomplete.userLanguageModel = desiredUserLM
            autocomplete.spatialOffsets = desiredSpatialOffsets
            if userWordsSynced {
                autocomplete.userWords = englishUserWordsStore.allWords
            }
            setAutocomplete(autocomplete)
        }
        StickerRenderer.shared.invalidateCustomCache()
        if emojiKeyboardView.superview != nil {
            emojiKeyboardView.reloadStickers()
        }
        render()
        apply(session.contextDidChange(contextBefore))
    }

    private func setKeyboardAlignment(_ alignment: KeyboardAlignment, animated: Bool) {
        guard alignment != keyboardAlignment else { return }
        keyboardAlignment = alignment
        alignmentStore.save(alignment)
        render(animatedOneHanded: animated)
    }

    private var currentAllowsAutocorrection: Bool {
        guard textDocumentProxy.isSecureTextEntry != true else { return false }
        if let contentType = textDocumentProxy.textContentType,
           contentType == .password || contentType == .newPassword {
            return false
        }
        return textDocumentProxy.autocorrectionType != .no
            && textDocumentProxy.keyboardType != .URL
            && textDocumentProxy.keyboardType != .emailAddress
    }

    private func shouldShowTopBar(for state: InputMethodState, allowsAutocorrection: Bool) -> Bool {
        if currentDictationBarMode != .hidden {
            return true
        }
        if canShowDictationMic || canShowQuickActions {
            return true
        }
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

    private func updateOneHandedLayout(
        showsCandidateBar: Bool,
        overrideBarHeight: CGFloat? = nil,
        allowsFullWidthDockButtons: Bool = true,
        pastePresentation: PasteButtonPresentation = .hidden,
        showsMicButton: Bool = false,
        showsQuickActionButton: Bool = false,
        animated: Bool
    ) {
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
        let showsFullWidthDockButtons = allowsFullWidthDockButtons
            && oneHanded.supportsAlignment
            && oneHanded.activeAlignment == .full
        // Keep dock buttons at least 44pt tall even in compact height so they meet HIG touch target minimums.
        let activeBarHeight = showsFullWidthDockButtons ? max(barHeight, 44) : barHeight
        let desiredBarHeight = overrideBarHeight
            ?? ((showsCandidateBar || showsFullWidthDockButtons) ? activeBarHeight : 0)
        let micRightEdge: CGFloat = showsFullWidthDockButtons ? Self.barDockInset : 6
        let desiredMicRight = -micRightEdge
        let micTrailingInset: CGFloat = showsMicButton
            ? micRightEdge + Self.micButtonWidth + Self.pasteBarGap
            : (showsFullWidthDockButtons ? Self.barDockInset : 0)
        let compactRightEdge: CGFloat = showsMicButton
            ? micTrailingInset
            : (showsFullWidthDockButtons ? Self.barDockInset : Self.pasteEdgeInset)
        let compactIntrinsicWidth = compactPasteControl.intrinsicContentSize.width
        let compactWidth = compactIntrinsicWidth > 0 && compactIntrinsicWidth != UIView.noIntrinsicMetric
            ? compactIntrinsicWidth
            : Self.fallbackCompactPasteWidth
        let quickActionLeftEdge: CGFloat = showsFullWidthDockButtons ? Self.barDockInset : 6
        let desiredBarLeftInset: CGFloat = showsQuickActionButton
            ? quickActionLeftEdge + Self.micButtonWidth + Self.pasteBarGap
            : (showsFullWidthDockButtons ? Self.barDockInset : 0)
        let desiredBarRightInset: CGFloat = switch pastePresentation {
        case .compact:
            compactRightEdge + compactWidth + Self.pasteBarGap
        case .labeled, .hidden:
            micTrailingInset
        }
        let pasteCenterOffset = desiredBarHeight > 40 ? Self.contentCenterFromBottom : desiredBarHeight / 2

        let layoutChanged = oneHanded != lastOneHandedLayout
        let buttonsChanged = leftDockButton.isHidden == showsFullWidthDockButtons
            || micBarButton.isHidden == showsMicButton
            || micButtonRightConstraint?.constant != desiredMicRight
            || quickActionButton.isHidden == showsQuickActionButton
            || quickActionButtonLeftConstraint?.constant != quickActionLeftEdge
            || barContentLeftConstraint?.constant != desiredBarLeftInset
        let barHeightChanged = barHeightConstraint?.constant != desiredBarHeight
        let pasteChanged = pastePresentation != lastPasteButtonPresentation
            || barContentRightConstraint?.constant != -desiredBarRightInset
            || compactPasteRightConstraint?.constant != -compactRightEdge
            || labeledPasteCenterYConstraint?.constant != -pasteCenterOffset
        guard layoutChanged || buttonsChanged || barHeightChanged || pasteChanged else { return }
        lastOneHandedLayout = oneHanded
        lastPasteButtonPresentation = pastePresentation

        barHeightConstraint?.constant = desiredBarHeight
        leftDockButton.isHidden = !showsFullWidthDockButtons
        rightDockButton.isHidden = !showsFullWidthDockButtons
        micBarButton.isHidden = !showsMicButton
        micButtonRightConstraint?.constant = desiredMicRight
        quickActionButton.isHidden = !showsQuickActionButton
        quickActionButtonLeftConstraint?.constant = quickActionLeftEdge
        barContentLeftConstraint?.constant = desiredBarLeftInset
        barContentRightConstraint?.constant = -desiredBarRightInset
        compactPasteRightConstraint?.constant = -compactRightEdge
        labeledPasteCenterYConstraint?.constant = -pasteCenterOffset
        compactPasteCenterYConstraint?.constant = -pasteCenterOffset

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

    private func render(animatedOneHanded: Bool = false) {
        let fieldAutocapitalization: Autocapitalization = switch textDocumentProxy.autocapitalizationType {
        case .some(.none): .none
        case .words: .words
        case .allCharacters: .allCharacters
        default: .sentences
        }
        let allowsAutocorrection = currentAllowsAutocorrection
        let activeAlignment = KeyboardGeometry.oneHandedLayout(
            alignment: keyboardAlignment,
            inWidth: view.bounds.width,
            foldedWidth: foldedWidth
        ).activeAlignment
        let traits = HostTraits(
            autocapitalization: settings.autocapitalization(forField: fieldAutocapitalization),
            returnKeyType: (textDocumentProxy.returnKeyType ?? .default).core,
            needsGlobeKey: needsInputModeSwitchKey,
            allowsAutocorrection: allowsAutocorrection,
            showsNextWordPredictions: allowsAutocorrection && settings.predictiveText,
            allowsPersonalizedLearning: allowsAutocorrection && settings.personalizedLearning,
            keyboardAlignment: activeAlignment
        )
        if session.traits != traits {
            session.traits = traits
        }

        let mechanicalTheme = settings.mechanicalKeycaps
            ? MechanicalKeyboardTheme.theme(for: settings.resolvedMechanicalThemeSound)
            : nil
        keyboardView.isCompactHeight = isCompactHeight
        keyboardView.mechanicalTheme = mechanicalTheme
        updateMechanicalChassisAppearance(theme: mechanicalTheme)

        quickActions.panel.isOnMechanicalCase = mechanicalTheme != nil
        quickActions.updateViews(isCompactHeight: isCompactHeight)
        if quickActions.flow.showsPanel {
            renderQuickActionPanel(animatedOneHanded: animatedOneHanded)
            return
        }
        quickActions.panel.isHidden = true
        if let composer = quickActions.composerSession {
            renderQuickActionComposer(composer, animatedOneHanded: animatedOneHanded)
            return
        }
        quickActions.composerBar.isHidden = true
        composerHeightConstraint?.constant = 0
        barContentTopConstraint?.constant = 0

        switch emojiPresentation {
        case .picker(let originModeID):
            let baseState = session.state
            topBarContainer.isHidden = true
            keyboardView.isHidden = true
            emojiSearchBar.isHidden = true
            labeledPasteControl.isHidden = true
            compactPasteControl.isHidden = true
            dictationBarView.mode = .hidden
            ensureEmojiKeyboardMounted()
            emojiKeyboardView.isCompactHeight = isCompactHeight
            emojiKeyboardView.languageID = originModeID.language
            emojiKeyboardView.isHidden = false
            // Give the 3-tab emoji/stickers/text-emoji panel comfortable native height even in URL fields.
            updateOneHandedLayout(
                showsCandidateBar: true,
                overrideBarHeight: max(barHeight, isCompactHeight ? 42 : 66),
                allowsFullWidthDockButtons: false,
                pastePresentation: .hidden,
                showsMicButton: false,
                animated: animatedOneHanded
            )
            updateKeysHeight(for: baseState)
            return

        case .search(let originModeID):
            guard let searchSession else {
                emojiPresentation = .hidden
                break
            }
            let searchState = searchSession.state
            let showsCandidateStrip = !searchState.candidates.isEmpty
            let emojis = currentEmojiSearchResults(
                originModeID: originModeID,
                activeModeID: searchSession.activeMode.id
            )

            emojiKeyboardView.isHidden = true
            topBarContainer.isHidden = false
            keyboardView.isHidden = false
            candidateBar.isHidden = true
            suggestionBar.isHidden = true
            labeledPasteControl.isHidden = true
            compactPasteControl.isHidden = true
            dictationBarView.mode = .hidden
            emojiSearchBar.isHidden = false
            emojiSearchBar.isCompactHeight = isCompactHeight
            emojiSearchBar.model = EmojiSearchBarView.Model(
                languageID: originModeID.language,
                query: searchQuery,
                markedText: searchMarkedText,
                emojis: emojis,
                candidates: searchState.candidates,
                showsCandidateStrip: showsCandidateStrip
            )

            keyboardView.isCompactHeight = isCompactHeight
            keyboardView.layout = searchState.layout
            keyboardView.alternatives = searchState.alternatives
            keyboardView.hitTestCharacterWeights = [:]
            keyboardView.hitTestSpaceWeight = 0

            let searchBarHeight = emojiSearchBar.preferredHeight(
                forCompactHeight: isCompactHeight,
                showsCandidateStrip: showsCandidateStrip
            )
            updateOneHandedLayout(
                showsCandidateBar: true,
                overrideBarHeight: searchBarHeight,
                allowsFullWidthDockButtons: false,
                pastePresentation: .hidden,
                showsMicButton: false,
                animated: animatedOneHanded
            )
            updateKeysHeight(for: searchState)
            return

        case .hidden:
            break
        }

        if emojiKeyboardView.superview != nil {
            emojiKeyboardView.isHidden = true
        }
        emojiSearchBar.isHidden = true
        topBarContainer.isHidden = false
        keyboardView.isHidden = false

        let state = session.state
        keyboardView.layout = state.layout
        keyboardView.alternatives = state.alternatives
        keyboardView.hitTestCharacterWeights = state.characterWeights
        keyboardView.hitTestSpaceWeight = state.spaceWeight

        let showsTopBar = shouldShowTopBar(for: state, allowsAutocorrection: allowsAutocorrection)
        updateBars(for: state, languageID: session.activeMode.language.id, showsIdlePunctuation: showsTopBar)
        let suggestions = state.wordSuggestions

        dictationState = dictationState.expiringAbandonedSession()
        let dictationMode = currentDictationBarMode
        dictationBarView.mode = dictationMode
        let showsDictationOverlay = dictationMode != .hidden
        let showsMicButton = canShowDictationMic && !showsDictationOverlay
        micBarButton.isWarm = dictationState.isReadyForInPlaceDictation()
        micBarButton.isListening = dictationState.phase == .listening && dictationState.purpose == .dictation

        let showsSuggestionBar = !showsDictationOverlay && candidateBar.isHidden && showsTopBar && session.activeMode.language.id == Self.englishID
        let hasSuggestionContent = !(suggestions?.words.isEmpty ?? true)
            || suggestions?.autocorrection != nil
            || suggestions?.userWordAction != nil
        let hasBarContent = !candidateBar.isHidden || (showsSuggestionBar && hasSuggestionContent)
        let pastePresentation: PasteButtonPresentation = showsDictationOverlay
            ? .hidden
            : PasteButtonPresentation.resolve(
                hasFullAccess: hasFullAccess,
                hasPasteableClipboard: hasPasteableClipboard,
                isEmojiPresented: false,
                isComposing: state.composition != nil,
                hasBarContent: hasBarContent
            )

        let showsQuickActionButton = QuickActionButtonVisibility.isVisible(
            isAvailable: canShowQuickActions && !showsDictationOverlay,
            isComposing: state.composition != nil,
            showsSuggestions: !state.candidates.isEmpty || (showsSuggestionBar && hasSuggestionContent),
            contextBefore: contextBefore
        )

        if showsDictationOverlay {
            candidateBar.isHidden = true
        }
        labeledPasteControl.isHidden = pastePresentation != .labeled
        compactPasteControl.isHidden = pastePresentation != .compact
        suggestionBar.isHidden = !showsSuggestionBar || pastePresentation == .labeled

        updateOneHandedLayout(
            showsCandidateBar: showsTopBar || pastePresentation != .hidden,
            allowsFullWidthDockButtons: !showsDictationOverlay,
            pastePresentation: pastePresentation,
            showsMicButton: showsMicButton,
            showsQuickActionButton: showsQuickActionButton,
            animated: animatedOneHanded
        )
        updateKeysHeight(for: state)
        updateMechanicalChassisFrame()
    }

    /// Fills the candidate and suggestion bars. Shared by the host field and the Quick Actions command line.
    private func updateBars(for state: InputMethodState, languageID: String, showsIdlePunctuation: Bool) {
        candidateBar.bottomVisualGap = keyboardView.topEdgeInset
        let composingText = state.composition?.presentation == .bar ? state.composition?.text : nil
        if composingText != nil || !state.candidates.isEmpty {
            candidateBar.model = CandidateBarView.Model(
                composingText: composingText,
                candidates: state.candidates,
                emphasizesLeadingCandidate: state.composition != nil,
                isSubtle: false
            )
            candidateBar.isHidden = false
        } else if languageID == Self.chineseID && showsIdlePunctuation {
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
            if emojiKeyboardView.superview != nil {
                emojiKeyboardView.overrideUserInterfaceStyle = .unspecified
            }
            quickActions.panel.overrideUserInterfaceStyle = .unspecified
        }
    }
}

/// UIKit declares this as never missing, but it can be.
@objc private protocol DocumentIdentifying {
    @objc(documentIdentifier) optional var documentIdentifierIfAny: NSUUID? { get }
}

@objc private protocol ExtensionURLOpening {
    @objc(openURL:options:completionHandler:)
    optional func openURL(_ url: URL, options: [AnyHashable: Any], completionHandler: ((Bool) -> Void)?)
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
