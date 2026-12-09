import KeyboardCore
import UIKit

/// The extension's entry point. It connects the parts: `KeyboardSession` runs
/// the active language's input method and says what to draw, `KeyboardView`
/// and `CandidateBarView` draw it and report presses, and `textDocumentProxy`
/// is the host app's text.
final class KeyboardViewController: UIInputViewController {
    // The extension's own defaults. The host app is a separate process and
    // cannot see them; sharing settings with it would need an App Group.
    private let session = KeyboardSession(preferences: UserDefaultsInputModePreferences())
    private let keyboardView = KeyboardView()
    private let candidateBar = CandidateBarView()
    private var heightConstraint: NSLayoutConstraint?
    private var candidateBarHeightConstraint: NSLayoutConstraint?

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

        candidateBar.translatesAutoresizingMaskIntoConstraints = false
        keyboardView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(candidateBar)
        view.addSubview(keyboardView)
        // Zero while the input method has nothing to show in the bar.
        let candidateBarHeightConstraint = candidateBar.heightAnchor.constraint(equalToConstant: 0)
        self.candidateBarHeightConstraint = candidateBarHeightConstraint
        let heightConstraint = keyboardView.heightAnchor.constraint(equalToConstant: 0)
        // Just below required, so it yields while the system is still sizing
        // the keyboard instead of logging a constraint conflict.
        heightConstraint.priority = .required - 1
        self.heightConstraint = heightConstraint
        NSLayoutConstraint.activate([
            keyboardView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            keyboardView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            candidateBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            candidateBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            candidateBar.topAnchor.constraint(equalTo: view.topAnchor),
            candidateBarHeightConstraint,
            keyboardView.topAnchor.constraint(equalTo: candidateBar.bottomAnchor),
            keyboardView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            heightConstraint,
        ])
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

    private var isCompact: Bool {
        // Compact height means an iPhone in landscape.
        traitCollection.verticalSizeClass == .compact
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

    /// Picks up the text around the cursor. The host text field's traits are
    /// picked up on every `render`.
    private func syncWithHost() {
        render()
        apply(session.contextDidChange(contextBefore))
    }

    private func render() {
        let autocapitalization: Autocapitalization = switch textDocumentProxy.autocapitalizationType {
        case .some(.none): .none
        case .words: .words
        case .allCharacters: .allCharacters
        default: .sentences
        }
        let traits = HostTraits(
            autocapitalization: autocapitalization,
            returnKeyType: (textDocumentProxy.returnKeyType ?? .default).core,
            showsGlobeKey: needsInputModeSwitchKey
        )
        if session.traits != traits {
            session.traits = traits
        }

        let state = session.state
        keyboardView.layout = state.layout
        keyboardView.alternatives = state.alternatives
        candidateBar.model = CandidateBarView.Model(
            composingText: state.composition?.presentation == .bar ? state.composition?.text : nil,
            candidates: state.candidates
        )
        candidateBar.isHidden = !state.showsCandidateBar
        candidateBarHeightConstraint?.constant = state.showsCandidateBar ? (isCompact ? 34 : 42) : 0
        heightConstraint?.constant = CGFloat(state.layout.rows) * (isCompact ? 40 : 54)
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
