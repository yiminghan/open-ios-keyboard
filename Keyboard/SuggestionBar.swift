import UIKit

final class SuggestionBar: UIView {
    struct Autocorrection: Equatable {
        var typed: String
        var replacement: String
    }

    var suggestions: [String] = [] {
        didSet {
            guard suggestions != oldValue else { return }
            update()
        }
    }

    var autocorrection: Autocorrection? {
        didSet {
            guard autocorrection != oldValue else { return }
            update()
        }
    }

    var prompt: String? {
        didSet {
            guard prompt != oldValue else { return }
            update()
        }
    }

    var placeholder: String? {
        didSet { update() }
    }

    var onSelect: ((String) -> Void)?
    var onKeepTypedWord: (() -> Void)?
    var onPromptTap: (() -> Void)?

    private enum Slot {
        case typedWord(String)
        case suggestion(String, isAutocorrection: Bool)
    }

    private static let slotCount = 3

    private var slots: [Slot] = []
    private let buttons = (0..<SuggestionBar.slotCount).map { _ in SuggestionButton() }
    private let dividers = (1..<SuggestionBar.slotCount).map { _ in UIView() }
    private let promptButton = SuggestionButton()
    private let placeholderLabel = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .hitTestClear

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
        if let autocorrection {
            let others = suggestions.filter { $0 != autocorrection.replacement && $0 != autocorrection.typed }
            slots = [.typedWord(autocorrection.typed), .suggestion(autocorrection.replacement, isAutocorrection: true)]
                + others.prefix(Self.slotCount - 2).map { .suggestion($0, isAutocorrection: false) }
        } else {
            slots = suggestions.prefix(Self.slotCount).map { .suggestion($0, isAutocorrection: false) }
        }

        for (index, button) in buttons.enumerated() {
            switch slots.indices.contains(index) ? slots[index] : nil {
            case .typedWord(let word):
                button.setTitle("“\(word)”", for: .normal)
                button.isEmphasized = false
            case .suggestion(let word, let isAutocorrection):
                button.setTitle(word, for: .normal)
                button.isEmphasized = isAutocorrection
            case nil:
                button.setTitle(nil, for: .normal)
                button.isEmphasized = false
            }
            button.isHidden = index >= slots.count
        }
        for (index, divider) in dividers.enumerated() {
            divider.isHidden = slots.count < index + 2
        }
        let showsPrompt = slots.isEmpty && prompt != nil
        promptButton.setTitle(prompt, for: .normal)
        promptButton.isHidden = !showsPrompt
        placeholderLabel.text = placeholder
        placeholderLabel.isHidden = !slots.isEmpty || showsPrompt
    }

    private func select(_ index: Int) {
        guard slots.indices.contains(index) else { return }
        switch slots[index] {
        case .typedWord: onKeepTypedWord?()
        case .suggestion(let word, _): onSelect?(word)
        }
    }
}

private final class SuggestionButton: UIButton {
    var isEmphasized = false {
        didSet {
            guard isEmphasized != oldValue else { return }
            titleLabel?.font = .systemFont(ofSize: 17, weight: isEmphasized ? .semibold : .regular)
            updateBackground()
        }
    }

    override var isHighlighted: Bool {
        didSet { updateBackground() }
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

    private func updateBackground() {
        let opacity: CGFloat = switch (isEmphasized, isHighlighted) {
        case (false, false): 0
        case (true, false): 0.08
        case (false, true): 0.12
        case (true, true): 0.2
        }
        backgroundColor = opacity > 0 ? UIColor.label.withAlphaComponent(opacity) : .clear
    }
}
