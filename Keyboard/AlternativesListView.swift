import KeyboardCore
import UIKit

final class AlternativesListView: UIView {
    enum Appearance {
        case keycap
        case grid
    }

    var appearance: Appearance = .keycap {
        didSet {
            guard appearance != oldValue else { return }
            updateAppearance()
        }
    }

    var visibleRowCount: Int = 4 {
        didSet {
            guard visibleRowCount != oldValue else { return }
            updateRowHeights()
        }
    }

    var alternatives: [Candidate] = [] {
        didSet {
            guard alternatives != oldValue else { return }
            reload()
        }
    }

    var onSelect: ((Candidate) -> Void)?

    private static let keycapRowHeight: CGFloat = 36

    private let scrollView = UIScrollView()
    private let stackView = UIStackView()
    private var rowHeightConstraints: [NSLayoutConstraint] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        layer.cornerCurve = .continuous
        clipsToBounds = true

        scrollView.showsVerticalScrollIndicator = true
        scrollView.alwaysBounceVertical = true
        if #available(iOS 26.0, *) {
            scrollView.topEdgeEffect.isHidden = true
            scrollView.bottomEdgeEffect.isHidden = true
        }
        stackView.axis = .vertical
        scrollView.addSubview(stackView)
        addSubview(scrollView)

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        stackView.translatesAutoresizingMaskIntoConstraints = false
        let content = scrollView.contentLayoutGuide
        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
            stackView.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stackView.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stackView.topAnchor.constraint(equalTo: content.topAnchor),
            stackView.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            stackView.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor),
        ])

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.updateBorderColor()
        }
        updateAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        updateRowHeights()
    }

    private var rowHeight: CGFloat {
        if appearance == .grid, bounds.height > 0, visibleRowCount > 0 {
            return bounds.height / CGFloat(visibleRowCount)
        }
        return Self.keycapRowHeight
    }

    private func updateAppearance() {
        switch appearance {
        case .keycap:
            backgroundColor = .modifierKey
            layer.cornerRadius = 5
            layer.borderWidth = 0
        case .grid:
            backgroundColor = .gridModifierKey
            layer.cornerRadius = 0
            layer.borderWidth = 0.5
        }
        updateBorderColor()
        reload()
    }

    private func updateBorderColor() {
        layer.borderColor = appearance == .grid
            ? UIColor.gridHairline.resolvedColor(with: traitCollection).cgColor
            : nil
    }

    private func updateRowHeights() {
        let height = rowHeight
        for constraint in rowHeightConstraints where constraint.constant != height {
            constraint.constant = height
        }
    }

    private func reload() {
        stackView.arrangedSubviews.forEach { $0.removeFromSuperview() }
        rowHeightConstraints = []
        let height = rowHeight
        for alternative in alternatives {
            let button = makeButton(for: alternative)
            let heightConstraint = button.heightAnchor.constraint(equalToConstant: height)
            heightConstraint.isActive = true
            rowHeightConstraints.append(heightConstraint)
            stackView.addArrangedSubview(button)
        }
        scrollView.contentOffset = .zero
    }

    private func makeButton(for alternative: Candidate) -> UIButton {
        let button = AlternativeButton(appearance: appearance, primaryAction: UIAction { [weak self] _ in
            self?.onSelect?(alternative)
        })
        button.setTitle(alternative.text, for: .normal)
        button.setTitleColor(.label, for: .normal)
        button.setTitleColor(.secondaryLabel, for: .highlighted)
        button.titleLabel?.font = .systemFont(ofSize: 17)
        button.titleLabel?.adjustsFontSizeToFitWidth = true
        button.titleLabel?.minimumScaleFactor = 0.6
        button.accessibilityLabel = alternative.text
        return button
    }
}

private final class AlternativeButton: UIButton {
    private let appearance: AlternativesListView.Appearance
    private let divider = UIView()

    init(appearance: AlternativesListView.Appearance, primaryAction: UIAction) {
        self.appearance = appearance
        super.init(frame: .zero)
        addAction(primaryAction, for: .primaryActionTriggered)
        if appearance == .grid {
            divider.backgroundColor = .gridHairline
            divider.isUserInteractionEnabled = false
            addSubview(divider)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if appearance == .grid {
            divider.frame = CGRect(x: 0, y: bounds.height - 0.5, width: bounds.width, height: 0.5)
        }
    }

    override var isHighlighted: Bool {
        didSet {
            guard appearance == .grid else { return }
            backgroundColor = isHighlighted ? .gridHighlightedKey : .clear
        }
    }
}
