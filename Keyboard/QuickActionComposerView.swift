import UIKit

final class QuickActionBarButton: UIButton {
    private static let contentCenterFromBottom: CGFloat = 21.5

    override var isHighlighted: Bool {
        didSet { updateAppearance() }
    }

    init(action: @escaping () -> Void) {
        super.init(frame: .zero)
        layer.cornerRadius = 8
        layer.cornerCurve = .continuous
        accessibilityLabel = "Quick Actions"
        setImage(UIImage(
            systemName: "bolt.fill",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .medium)
        ), for: .normal)
        addAction(UIAction { _ in action() }, for: .touchUpInside)
        updateAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let targetY = bounds.height > 40 ? bounds.height - Self.contentCenterFromBottom : bounds.midY
        imageView?.center = CGPoint(x: bounds.midX, y: targetY)
    }

    private func updateAppearance() {
        tintColor = isHighlighted ? .systemBlue : .secondaryLabel
        backgroundColor = isHighlighted ? UIColor.systemBlue.withAlphaComponent(0.14) : .hitTestClear
    }
}

/// The line a command or detail is typed into. The host app never sees this text.
final class QuickActionComposerView: UIView {
    struct Model: Equatable {
        var text = ""
        var markedText = ""
        var placeholder = ""
        /// Names the detail being edited.
        var fieldName: String?
    }

    var model = Model() {
        didSet {
            guard model != oldValue else { return }
            applyModel()
        }
    }

    var isCompactHeight = false {
        didSet {
            guard isCompactHeight != oldValue else { return }
            setNeedsLayout()
        }
    }

    var onBack: (() -> Void)?
    var onClear: (() -> Void)?

    static func preferredHeight(compact: Bool) -> CGFloat { compact ? 36 : 44 }

    private let backButton = UIButton(type: .system)
    private let clearButton = UIButton(type: .system)
    private let fieldPill = UIView()
    private let icon = UIImageView()
    private let nameLabel = UILabel()
    private let textLabel = UILabel()
    private let caret = UIView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .hitTestClear

        backButton.setImage(UIImage(
            systemName: "chevron.left",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold)
        ), for: .normal)
        backButton.tintColor = .label
        backButton.accessibilityLabel = "Back"
        backButton.addAction(UIAction { [weak self] _ in self?.onBack?() }, for: .touchUpInside)
        addSubview(backButton)

        fieldPill.backgroundColor = .emojiSearchBarFill
        fieldPill.layer.cornerRadius = 12
        fieldPill.layer.cornerCurve = .continuous
        fieldPill.clipsToBounds = true
        addSubview(fieldPill)

        icon.image = UIImage(
            systemName: "bolt.fill",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .medium)
        )
        icon.tintColor = .systemBlue
        icon.contentMode = .center
        fieldPill.addSubview(icon)

        nameLabel.font = .systemFont(ofSize: 13)
        nameLabel.textColor = .secondaryLabel
        fieldPill.addSubview(nameLabel)

        textLabel.lineBreakMode = .byTruncatingHead
        fieldPill.addSubview(textLabel)

        caret.backgroundColor = .systemBlue
        caret.layer.cornerRadius = 0.75
        fieldPill.addSubview(caret)

        clearButton.setImage(UIImage(
            systemName: "xmark.circle.fill",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 15)
        ), for: .normal)
        clearButton.tintColor = .tertiaryLabel
        clearButton.accessibilityLabel = "Clear"
        clearButton.addAction(UIAction { [weak self] _ in self?.onClear?() }, for: .touchUpInside)
        fieldPill.addSubview(clearButton)

        isAccessibilityElement = false
        applyModel()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        caret.layer.removeAnimation(forKey: "blink")
        guard window != nil else { return }
        let blink = CABasicAnimation(keyPath: "opacity")
        blink.fromValue = 1
        blink.toValue = 0
        blink.duration = 0.55
        blink.autoreverses = true
        blink.repeatCount = .infinity
        caret.layer.add(blink, forKey: "blink")
    }

    private var hasText: Bool { !model.text.isEmpty || !model.markedText.isEmpty }

    private func applyModel() {
        let font = UIFont.systemFont(ofSize: 16)
        if hasText {
            let text = NSMutableAttributedString(string: model.text, attributes: [.font: font, .foregroundColor: UIColor.label])
            text.append(NSAttributedString(string: model.markedText, attributes: [
                .font: font,
                .foregroundColor: UIColor.systemBlue,
                .underlineStyle: NSUnderlineStyle.single.rawValue,
            ]))
            textLabel.attributedText = text
        } else {
            textLabel.attributedText = NSAttributedString(
                string: model.placeholder,
                attributes: [.font: font, .foregroundColor: UIColor.secondaryLabel]
            )
        }
        nameLabel.text = model.fieldName
        nameLabel.isHidden = model.fieldName == nil
        icon.isHidden = model.fieldName != nil
        clearButton.isHidden = !hasText
        textLabel.accessibilityLabel = hasText ? model.text + model.markedText : model.placeholder
        textLabel.accessibilityIdentifier = "quickActionComposer"
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let height: CGFloat = isCompactHeight ? 30 : 36
        let y = bounds.height - height
        backButton.frame = CGRect(x: 4, y: y, width: 36, height: height)
        fieldPill.frame = CGRect(x: 42, y: y, width: max(0, bounds.width - 50), height: height)
        var x: CGFloat = 10
        if nameLabel.isHidden {
            icon.frame = CGRect(x: 8, y: 0, width: 20, height: height)
            x = 32
        } else {
            let width = ceil(nameLabel.intrinsicContentSize.width)
            nameLabel.frame = CGRect(x: 12, y: 0, width: width, height: height)
            x = 12 + width + 10
        }
        let clearWidth: CGFloat = 34
        clearButton.frame = CGRect(x: fieldPill.bounds.width - clearWidth, y: 0, width: clearWidth, height: height)
        let available = max(0, fieldPill.bounds.width - x - clearWidth - 2)
        textLabel.frame = CGRect(x: x, y: 0, width: available, height: height)
        let measured = hasText ? ceil(textLabel.attributedText?.size().width ?? 0) + 1 : 0
        caret.frame = CGRect(x: x + min(measured, available), y: (height - 20) / 2, width: 1.5, height: 20)
    }
}
