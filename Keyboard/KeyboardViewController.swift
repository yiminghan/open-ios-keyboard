import KeyboardCore
import UIKit

/// The extension's entry point. It connects the three parts: `KeyboardEngine`
/// decides what a key press does, `KeyboardView` draws keys and reports
/// presses, and `textDocumentProxy` is the host app's text.
final class KeyboardViewController: UIInputViewController {
    private let layout = KeyboardLayout.english
    private var engine = KeyboardEngine()
    private let keyboardView = KeyboardView()
    private var heightConstraint: NSLayoutConstraint?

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

        keyboardView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(keyboardView)
        let heightConstraint = keyboardView.heightAnchor.constraint(equalToConstant: keyboardHeight)
        // Just below required, so it yields while the system is still sizing
        // the keyboard instead of logging a constraint conflict.
        heightConstraint.priority = .required - 1
        self.heightConstraint = heightConstraint
        NSLayoutConstraint.activate([
            keyboardView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            keyboardView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            keyboardView.topAnchor.constraint(equalTo: view.topAnchor),
            keyboardView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            heightConstraint,
        ])
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        syncWithHost()
    }

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        heightConstraint?.constant = keyboardHeight
        // `needsInputModeSwitchKey` is only reliable once the view is on screen.
        render()
    }

    override func textDidChange(_ textInput: (any UITextInput)?) {
        super.textDidChange(textInput)
        syncWithHost()
    }

    // MARK: -

    private var keyboardHeight: CGFloat {
        // Compact height means an iPhone in landscape.
        let rowHeight: CGFloat = traitCollection.verticalSizeClass == .compact ? 40 : 54
        return rowHeight * 4
    }

    private func handle(_ key: Key) {
        let edits = engine.press(
            key,
            contextBefore: textDocumentProxy.documentContextBeforeInput ?? "",
            at: ProcessInfo.processInfo.systemUptime
        )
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

    /// Picks up the host text field's traits and the text around the cursor.
    private func syncWithHost() {
        engine.autocapitalization = switch textDocumentProxy.autocapitalizationType {
        case .some(.none): .none
        case .words: .words
        case .allCharacters: .allCharacters
        default: .sentences
        }
        engine.contextDidChange(textDocumentProxy.documentContextBeforeInput ?? "")
        render()
    }

    private func render() {
        let returnKeyType = textDocumentProxy.returnKeyType ?? .default
        keyboardView.model = KeyboardView.Model(
            rows: layout.rows(for: engine.page, showsGlobe: needsInputModeSwitchKey),
            shift: engine.shift,
            returnKeyTitle: returnKeyType.title,
            returnKeyIsProminent: returnKeyType != .default
        )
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
