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

    var onSelect: ((String) -> Void)?
    var onKeepTypedWord: (() -> Void)?
    var onPromptTap: (() -> Void)?

    private enum Slot {
        case typedWord(String)
        case suggestion(String, isAutocorrection: Bool)
    }

    private static let slotCount = 3
    private static let dividerHeight: CGFloat = 24
    /// Distance from the bar's bottom edge to the optical center of suggestion text and dividers.
    private static let contentCenterFromBottom: CGFloat = 21.5

    private var slots: [Slot] = []
    private let buttons = (0..<SuggestionBar.slotCount).map { _ in SuggestionButton() }
    private let dividers = (1..<SuggestionBar.slotCount).map { _ in UIView() }
    private let promptButton = SuggestionButton()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .hitTestClear

        promptButton.normalTitleColor = .systemBlue
        promptButton.addAction(UIAction { [weak self] _ in self?.onPromptTap?() }, for: .touchUpInside)
        addSubview(promptButton)

        for divider in dividers {
            divider.backgroundColor = .barDivider
            divider.isUserInteractionEnabled = false
            addSubview(divider)
        }
        for (index, button) in buttons.enumerated() {
            button.onHighlightChange = { [weak self] in
                self?.updateDividerVisibility()
            }
            button.addAction(UIAction { [weak self] _ in self?.select(index) }, for: .touchUpInside)
            addSubview(button)
        }
        registerForTraitChanges([UITraitDisplayScale.self]) { (self: Self, _) in
            self.setNeedsLayout()
        }
        update()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let contentCenterY = bounds.height > 40 ? bounds.height - Self.contentCenterFromBottom : bounds.midY
        promptButton.contentCenterY = contentCenterY
        promptButton.frame = bounds

        let slotWidth = bounds.width / CGFloat(Self.slotCount)
        for (index, button) in buttons.enumerated() {
            button.contentCenterY = contentCenterY
            button.frame = CGRect(
                x: CGFloat(index) * slotWidth,
                y: 0,
                width: slotWidth,
                height: bounds.height
            )
        }
        let scale = max(traitCollection.displayScale, 1)
        let dividerWidth: CGFloat = 1
        let dividerH = min(Self.dividerHeight, max(0, bounds.height - 12))
        let dividerY = ((contentCenterY - dividerH / 2) * scale).rounded() / scale
        for (index, divider) in dividers.enumerated() {
            let x = ((CGFloat(index + 1) * slotWidth - dividerWidth / 2) * scale).rounded() / scale
            divider.frame = CGRect(x: x, y: dividerY, width: dividerWidth, height: dividerH)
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
                button.titleText = "“\(word)”"
                button.isEmphasized = false
            case .suggestion(let word, let isAutocorrection):
                button.titleText = word
                button.isEmphasized = isAutocorrection
            case nil:
                button.titleText = nil
                button.isEmphasized = false
            }
            button.isHidden = index >= slots.count
        }
        let showsPrompt = slots.isEmpty && prompt != nil
        promptButton.titleText = prompt
        promptButton.isHidden = !showsPrompt
        updateDividerVisibility()
    }

    private func updateDividerVisibility() {
        let showsPrompt = slots.isEmpty && prompt != nil
        for (index, divider) in dividers.enumerated() {
            let left = buttons[index]
            let right = buttons[index + 1]
            let adjacentHasPill = (!left.isHidden && (left.isEmphasized || left.isHighlighted))
                || (!right.isHidden && (right.isEmphasized || right.isHighlighted))
            // Keep subtle slot dividers visible in the empty bar, but hide them beside active pills.
            divider.isHidden = showsPrompt || adjacentHasPill
        }
    }

    private func select(_ index: Int) {
        guard slots.indices.contains(index) else { return }
        switch slots[index] {
        case .typedWord: onKeepTypedWord?()
        case .suggestion(let word, _): onSelect?(word)
        }
    }
}

private final class SuggestionButton: UIControl {
    var titleText: String? {
        didSet {
            label.text = titleText
            accessibilityLabel = titleText
        }
    }

    var normalTitleColor: UIColor = .suggestionText {
        didSet { updateAppearance() }
    }

    var isEmphasized = false {
        didSet {
            guard isEmphasized != oldValue else { return }
            updateAppearance()
        }
    }

    var contentCenterY: CGFloat? {
        didSet {
            guard contentCenterY != oldValue else { return }
            setNeedsLayout()
        }
    }

    var onHighlightChange: (() -> Void)?

    override var isHighlighted: Bool {
        didSet {
            guard isHighlighted != oldValue else { return }
            updateAppearance()
            onHighlightChange?()
        }
    }

    private static let pillHeight: CGFloat = 30
    private static let pillHorizontalInset: CGFloat = 4
    private static let labelHorizontalInset: CGFloat = 10

    private let pillView = UIView()
    private let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isAccessibilityElement = true
        accessibilityTraits = .button

        pillView.layer.cornerRadius = 8
        pillView.layer.cornerCurve = .continuous
        pillView.isUserInteractionEnabled = false
        addSubview(pillView)

        label.textAlignment = .center
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.8
        label.lineBreakMode = .byTruncatingTail
        label.isUserInteractionEnabled = false
        addSubview(label)

        updateAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let centerY = contentCenterY ?? bounds.midY
        let pillH = min(Self.pillHeight, max(0, bounds.height - 6))
        pillView.frame = CGRect(
            x: Self.pillHorizontalInset,
            y: centerY - pillH / 2,
            width: max(0, bounds.width - Self.pillHorizontalInset * 2),
            height: pillH
        )
        label.frame = CGRect(
            x: Self.labelHorizontalInset,
            y: centerY - pillH / 2,
            width: max(0, bounds.width - Self.labelHorizontalInset * 2),
            height: pillH
        )
    }

    private func updateAppearance() {
        label.font = .systemFont(ofSize: 17, weight: isEmphasized ? .medium : .regular)
        label.textColor = isEmphasized ? .label : normalTitleColor
        let opacity: CGFloat = switch (isEmphasized, isHighlighted) {
        case (false, false): 0
        case (true, false): 0.08
        case (false, true): 0.12
        case (true, true): 0.18
        }
        pillView.backgroundColor = opacity > 0 ? UIColor.label.withAlphaComponent(opacity) : .clear
    }
}
