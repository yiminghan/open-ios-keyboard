import KeyboardCore
import UIKit

final class AlternativesListView: UIView, UIScrollViewDelegate {
    var keycapStyle: GridKeycapStyle? {
        didSet {
            if keycapStyle != oldValue { updateAppearance() }
        }
    }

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

    private let scrollContainer = UIView()
    private let scrollView = UIScrollView()
    private let stackView = UIStackView()
    private let bottomFadeMask = CAGradientLayer()
    private let moreIndicator = UIImageView()
    private var rowHeightConstraints: [NSLayoutConstraint] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        layer.cornerCurve = .continuous
        clipsToBounds = true

        scrollView.showsVerticalScrollIndicator = false
        scrollView.alwaysBounceVertical = true
        scrollView.delegate = self
        if #available(iOS 26.0, *) {
            scrollView.topEdgeEffect.isHidden = true
            scrollView.bottomEdgeEffect.isHidden = true
        }
        stackView.axis = .vertical
        scrollView.addSubview(stackView)
        scrollContainer.addSubview(scrollView)
        addSubview(scrollContainer)

        bottomFadeMask.startPoint = CGPoint(x: 0.5, y: 0)
        bottomFadeMask.endPoint = CGPoint(x: 0.5, y: 1)
        bottomFadeMask.colors = [UIColor.black.cgColor, UIColor.black.cgColor, UIColor.clear.cgColor]

        moreIndicator.image = UIImage(
            systemName: "chevron.compact.down",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
        )
        moreIndicator.tintColor = .scrollCueTint
        moreIndicator.contentMode = .center
        moreIndicator.isUserInteractionEnabled = false
        moreIndicator.isHidden = true
        addSubview(moreIndicator)

        scrollContainer.translatesAutoresizingMaskIntoConstraints = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        stackView.translatesAutoresizingMaskIntoConstraints = false
        let content = scrollView.contentLayoutGuide
        NSLayoutConstraint.activate([
            scrollContainer.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollContainer.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollContainer.topAnchor.constraint(equalTo: topAnchor),
            scrollContainer.bottomAnchor.constraint(equalTo: bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: scrollContainer.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: scrollContainer.trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: scrollContainer.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: scrollContainer.bottomAnchor),
            stackView.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stackView.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stackView.topAnchor.constraint(equalTo: content.topAnchor),
            stackView.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            stackView.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor),
        ])

        updateAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        updateRowHeights()
        updateBottomFadeMask()
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        updateBottomFadeMask()
    }

    private func updateBottomFadeMask() {
        let width = scrollContainer.bounds.width
        let height = scrollContainer.bounds.height
        let hasMoreBelow = height > 0
            && scrollView.contentSize.height > height + 2
            && scrollView.contentOffset.y + height < scrollView.contentSize.height - 2
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if hasMoreBelow {
            let fadeStart = max(0, (height - 18) / height)
            bottomFadeMask.frame = CGRect(x: 0, y: 0, width: width, height: height)
            bottomFadeMask.locations = [0, NSNumber(value: Double(fadeStart)), 1]
            scrollContainer.layer.mask = bottomFadeMask
        } else {
            scrollContainer.layer.mask = nil
        }
        CATransaction.commit()
        moreIndicator.isHidden = !hasMoreBelow
        moreIndicator.frame = CGRect(x: 0, y: max(0, height - 12), width: width, height: 10)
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
            backgroundColor = .keycapFill
            layer.cornerRadius = 8
        case .grid:
            backgroundColor = keycapStyle == nil ? .gridModifierKey : .clear
            layer.cornerRadius = 0
        }
        reload()
    }

    private func updateRowHeights() {
        let scale = max(traitCollection.displayScale, 1)
        for (index, constraint) in rowHeightConstraints.enumerated() {
            let targetHeight: CGFloat
            if appearance == .grid, bounds.height > 0, visibleRowCount > 0 {
                let rowStep = bounds.height / CGFloat(visibleRowCount)
                let top = (CGFloat(index) * rowStep * scale).rounded() / scale
                let bottom = (CGFloat(index + 1) * rowStep * scale).rounded() / scale
                targetHeight = max(1, bottom - top)
            } else {
                targetHeight = Self.keycapRowHeight
            }
            if abs(constraint.constant - targetHeight) > 0.001 {
                constraint.constant = targetHeight
            }
        }
    }

    private func reload() {
        stackView.arrangedSubviews.forEach { $0.removeFromSuperview() }
        rowHeightConstraints = []
        let height = rowHeight
        for (index, alternative) in alternatives.enumerated() {
            // Draw top dividers on rows 1+ to match KeyView's topDivider on the exact same pixel row.
            let showsDivider = index > 0
            let button = makeButton(for: alternative, showsDivider: showsDivider)
            let heightConstraint = button.heightAnchor.constraint(equalToConstant: height)
            heightConstraint.isActive = true
            rowHeightConstraints.append(heightConstraint)
            stackView.addArrangedSubview(button)
        }
        updateRowHeights()
        scrollView.contentOffset = .zero
        scrollView.layoutIfNeeded()
        updateBottomFadeMask()
    }

    private func makeButton(for alternative: Candidate, showsDivider: Bool) -> UIButton {
        let button = AlternativeButton(
            appearance: appearance,
            showsDivider: showsDivider && keycapStyle == nil,
            primaryAction: UIAction { [weak self] _ in
                self?.onSelect?(alternative)
            }
        )
        button.accessibilityLabel = alternative.text
        if let keycapStyle {
            button.keycap = keycapStyle.install(in: button)
            button.keycap?.content = .text(alternative.text, size: 17)
            return button
        }
        button.setTitle(alternative.text, for: .normal)
        button.setTitleColor(.label, for: .normal)
        button.setTitleColor(.secondaryLabel, for: .highlighted)
        button.titleLabel?.font = .systemFont(ofSize: 17)
        button.titleLabel?.adjustsFontSizeToFitWidth = true
        button.titleLabel?.minimumScaleFactor = 0.78
        return button
    }
}

private final class AlternativeButton: UIButton {
    var keycap: KeyView?
    private let appearance: AlternativesListView.Appearance
    private let showsDivider: Bool
    private let divider = UIView()

    init(appearance: AlternativesListView.Appearance, showsDivider: Bool, primaryAction: UIAction) {
        self.appearance = appearance
        self.showsDivider = showsDivider
        super.init(frame: .zero)
        addAction(primaryAction, for: .primaryActionTriggered)
        if appearance == .grid, showsDivider {
            divider.backgroundColor = .gridHairline
            divider.isUserInteractionEnabled = false
            addSubview(divider)
            registerForTraitChanges([UITraitDisplayScale.self]) { (self: Self, _) in
                self.setNeedsLayout()
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if appearance == .grid, showsDivider {
            let hairline = 1 / max(traitCollection.displayScale, 1)
            divider.frame = CGRect(x: 0, y: 0, width: bounds.width, height: hairline)
        }
    }

    override var isHighlighted: Bool {
        didSet {
            if let keycap {
                keycap.isHighlighted = isHighlighted
                return
            }
            backgroundColor = switch (appearance, isHighlighted) {
            case (.grid, true): .gridHighlightedKey
            case (.keycap, true): .keycapHighlightedFill
            default: .clear
            }
        }
    }
}
