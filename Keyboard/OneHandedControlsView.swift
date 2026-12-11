import KeyboardCore
import UIKit

final class OneHandedBarButton: UIButton {
    override var isHighlighted: Bool {
        didSet { updateAppearance() }
    }

    init(symbolName: String, accessibilityLabel: String, action: @escaping () -> Void) {
        super.init(frame: .zero)
        layer.cornerRadius = 8
        layer.cornerCurve = .continuous
        let config = UIImage.SymbolConfiguration(pointSize: 18, weight: .regular)
        setImage(UIImage(systemName: symbolName, withConfiguration: config), for: .normal)
        self.accessibilityLabel = accessibilityLabel
        addAction(UIAction { _ in action() }, for: .touchUpInside)
        updateAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private static let contentCenterFromBottom: CGFloat = 21.5

    override func layoutSubviews() {
        super.layoutSubviews()
        if let imageView, bounds.height > 40 {
            let targetY = bounds.height - Self.contentCenterFromBottom
            imageView.center = CGPoint(x: bounds.midX, y: targetY)
        }
    }

    private func updateAppearance() {
        tintColor = isHighlighted ? .label : .secondaryLabel
        backgroundColor = isHighlighted ? UIColor.label.withAlphaComponent(0.12) : .hitTestClear
    }
}

final class OneHandedGutterView: UIView {
    var alignment: KeyboardAlignment = .left {
        didSet {
            guard alignment != oldValue else { return }
            updateSwitchButton()
        }
    }

    var onSelectAlignment: ((KeyboardAlignment) -> Void)?

    private static let buttonSize: CGFloat = 48
    private static let buttonSpacing: CGFloat = 12

    private let switchSideButton = GutterActionButton()
    private let expandButton = GutterActionButton()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear

        switchSideButton.addAction(
            UIAction { [weak self] _ in
                guard let self else { return }
                let opposite: KeyboardAlignment = alignment == .left ? .right : .left
                onSelectAlignment?(opposite)
            },
            for: .touchUpInside
        )

        expandButton.setSymbol("arrow.left.and.right")
        expandButton.accessibilityLabel = "Expand keyboard to full width"
        expandButton.addAction(
            UIAction { [weak self] _ in
                self?.onSelectAlignment?(.full)
            },
            for: .touchUpInside
        )

        let stack = UIStackView(arrangedSubviews: [switchSideButton, expandButton])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = Self.buttonSpacing
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            switchSideButton.widthAnchor.constraint(equalToConstant: Self.buttonSize),
            switchSideButton.heightAnchor.constraint(equalToConstant: Self.buttonSize),
            expandButton.widthAnchor.constraint(equalToConstant: Self.buttonSize),
            expandButton.heightAnchor.constraint(equalToConstant: Self.buttonSize),
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])

        updateSwitchButton()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func updateSwitchButton() {
        switch alignment {
        case .left:
            switchSideButton.setSymbol("keyboard.onehanded.right")
            switchSideButton.accessibilityLabel = "Shift keyboard right"
        case .right, .full:
            switchSideButton.setSymbol("keyboard.onehanded.left")
            switchSideButton.accessibilityLabel = "Shift keyboard left"
        }
    }
}

private final class GutterActionButton: UIButton {
    override var isHighlighted: Bool {
        didSet { updateColors() }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        layer.cornerRadius = 14
        layer.cornerCurve = .continuous
        tintColor = .label
        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitDisplayScale.self]) { (self: Self, _) in
            self.updateBorder()
        }
        updateColors()
        updateBorder()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setSymbol(_ name: String) {
        let config = UIImage.SymbolConfiguration(pointSize: 20, weight: .regular)
        setImage(UIImage(systemName: name, withConfiguration: config), for: .normal)
    }

    private func updateColors() {
        backgroundColor = isHighlighted ? .gridHighlightedKey : .gridCharacterKey
    }

    private func updateBorder() {
        layer.borderWidth = 1 / max(traitCollection.displayScale, 1)
        layer.borderColor = UIColor.gridHairline.resolvedColor(with: traitCollection).cgColor
    }
}
