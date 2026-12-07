import UIKit

/// The bar above the keys. It offers words that complete the one being typed,
/// or failing that a single prompt, and shows a placeholder while there is
/// neither.
final class SuggestionBar: UIView {
    /// Best first. Only the first three are shown.
    var suggestions: [String] = [] {
        didSet {
            guard suggestions != oldValue else { return }
            update()
        }
    }

    /// An action offered while there are no suggestions, such as adding a word.
    var prompt: String? {
        didSet {
            guard prompt != oldValue else { return }
            update()
        }
    }

    /// Shown while there are no suggestions and no prompt.
    var placeholder: String? {
        didSet { update() }
    }

    var onSelect: ((String) -> Void)?
    var onPromptTap: (() -> Void)?

    private static let slotCount = 3

    private let buttons = (0..<SuggestionBar.slotCount).map { _ in SuggestionButton() }
    /// One between each pair of neighboring buttons.
    private let dividers = (1..<SuggestionBar.slotCount).map { _ in UIView() }
    private let promptButton = SuggestionButton()
    private let placeholderLabel = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        // Like the gaps between keys, a fully transparent bar would get no touches.
        backgroundColor = UIColor(white: 1, alpha: 0.001)

        placeholderLabel.textAlignment = .center
        placeholderLabel.font = .systemFont(ofSize: 13, weight: .medium)
        placeholderLabel.textColor = .secondaryLabel
        addSubview(placeholderLabel)

        promptButton.setTitleColor(.systemBlue, for: .normal)
        promptButton.addAction(UIAction { [weak self] _ in self?.onPromptTap?() }, for: .touchUpInside)
        addSubview(promptButton)

        for divider in dividers {
            divider.backgroundColor = .separator
            addSubview(divider)
        }
        for (index, button) in buttons.enumerated() {
            button.addAction(UIAction { [weak self] _ in self?.select(index) }, for: .touchUpInside)
            addSubview(button)
        }
        update()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        placeholderLabel.frame = bounds
        promptButton.frame = bounds.insetBy(dx: 3, dy: 4)
        let slotWidth = bounds.width / CGFloat(Self.slotCount)
        for (index, button) in buttons.enumerated() {
            button.frame = CGRect(x: CGFloat(index) * slotWidth, y: 0, width: slotWidth, height: bounds.height)
                .insetBy(dx: 3, dy: 4)
        }
        for (index, divider) in dividers.enumerated() {
            divider.frame = CGRect(x: CGFloat(index + 1) * slotWidth, y: 0, width: 1, height: bounds.height)
                .insetBy(dx: 0, dy: 11)
        }
    }

    private func update() {
        for (index, button) in buttons.enumerated() {
            let suggestion = suggestions.indices.contains(index) ? suggestions[index] : nil
            button.setTitle(suggestion, for: .normal)
            button.isHidden = suggestion == nil
        }
        for (index, divider) in dividers.enumerated() {
            divider.isHidden = suggestions.count < index + 2
        }
        let showsPrompt = suggestions.isEmpty && prompt != nil
        promptButton.setTitle(prompt, for: .normal)
        promptButton.isHidden = !showsPrompt
        placeholderLabel.text = placeholder
        placeholderLabel.isHidden = !suggestions.isEmpty || showsPrompt
    }

    private func select(_ index: Int) {
        guard suggestions.indices.contains(index) else { return }
        onSelect?(suggestions[index])
    }
}

private final class SuggestionButton: UIButton {
    override var isHighlighted: Bool {
        didSet {
            backgroundColor = isHighlighted ? UIColor.label.withAlphaComponent(0.12) : .clear
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        layer.cornerRadius = 6
        layer.cornerCurve = .continuous
        setTitleColor(.label, for: .normal)
        titleLabel?.font = .systemFont(ofSize: 17)
        titleLabel?.adjustsFontSizeToFitWidth = true
        titleLabel?.minimumScaleFactor = 0.6
        titleLabel?.lineBreakMode = .byTruncatingTail
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}
