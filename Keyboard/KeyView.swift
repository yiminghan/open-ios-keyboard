import UIKit

final class KeyView: UIView {
    enum Style {
        case character
        case modifier
        case prominent
    }

    enum Appearance {
        case keycap
        case grid
    }

    enum Content: Equatable {
        case text(String, size: CGFloat)
        case symbol(String)
    }

    var appearance: Appearance = .keycap {
        didSet {
            guard appearance != oldValue else { return }
            updateAppearance()
        }
    }

    var style: Style = .character {
        didSet { updateColors() }
    }

    var content: Content = .text("", size: 0) {
        didSet {
            guard content != oldValue else { return }
            updateContent()
        }
    }

    var secondaryText: String? {
        didSet {
            guard secondaryText != oldValue else { return }
            secondaryLabel.text = secondaryText
            setNeedsLayout()
        }
    }

    var isHighlighted = false {
        didSet { updateColors() }
    }

    var showsTopDivider = false {
        didSet {
            guard showsTopDivider != oldValue else { return }
            setNeedsLayout()
        }
    }

    var showsLeadingDivider = false {
        didSet {
            guard showsLeadingDivider != oldValue else { return }
            setNeedsLayout()
        }
    }

    private let label = UILabel()
    private let secondaryLabel = UILabel()
    private let imageView = UIImageView()
    private let topDivider = UIView()
    private let leadingDivider = UIView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false

        layer.cornerRadius = 5
        layer.cornerCurve = .continuous
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.3
        layer.shadowRadius = 0
        layer.shadowOffset = CGSize(width: 0, height: 1)

        label.textAlignment = .center
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.5
        imageView.contentMode = .center
        secondaryLabel.textAlignment = .center
        secondaryLabel.font = .systemFont(ofSize: 11)
        topDivider.backgroundColor = .gridHairline
        topDivider.isUserInteractionEnabled = false
        leadingDivider.backgroundColor = .gridHairline
        leadingDivider.isUserInteractionEnabled = false
        addSubview(label)
        addSubview(secondaryLabel)
        addSubview(imageView)
        addSubview(topDivider)
        addSubview(leadingDivider)
        registerForTraitChanges([UITraitDisplayScale.self]) { (self: Self, _) in
            self.setNeedsLayout()
        }
        updateAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if secondaryText == nil {
            label.frame = bounds.insetBy(dx: 2, dy: 0)
        } else {
            let secondaryHeight = min(16, bounds.height / 3)
            secondaryLabel.frame = CGRect(x: 2, y: 2, width: bounds.width - 4, height: secondaryHeight)
            label.frame = bounds.insetBy(dx: 2, dy: 0)
                .inset(by: UIEdgeInsets(top: secondaryHeight, left: 0, bottom: 2, right: 0))
        }
        imageView.frame = bounds
        let hairline = 1 / max(traitCollection.displayScale, 1)
        let isGrid = appearance == .grid
        topDivider.isHidden = !isGrid || !showsTopDivider
        leadingDivider.isHidden = !isGrid || !showsLeadingDivider
        if isGrid {
            let topInset = showsTopDivider ? hairline : 0
            topDivider.frame = CGRect(x: 0, y: 0, width: bounds.width, height: hairline)
            leadingDivider.frame = CGRect(x: 0, y: topInset, width: hairline, height: max(0, bounds.height - topInset))
        }
        layer.shadowPath = appearance == .keycap
            ? UIBezierPath(roundedRect: bounds, cornerRadius: layer.cornerRadius).cgPath
            : nil
    }

    private func updateAppearance() {
        switch appearance {
        case .keycap:
            layer.cornerRadius = 5
            layer.shadowOpacity = 0.3
        case .grid:
            layer.cornerRadius = 0
            layer.shadowOpacity = 0
            layer.shadowPath = nil
        }
        updateColors()
        setNeedsLayout()
    }

    private func updateContent() {
        switch content {
        case .text(let text, let size):
            label.text = text
            label.font = .systemFont(ofSize: size)
            imageView.image = nil
        case .symbol(let name):
            label.text = nil
            imageView.image = UIImage(
                systemName: name,
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 19, weight: .regular)
            )
        }
    }

    private func updateColors() {
        switch appearance {
        case .keycap:
            switch style {
            case .character:
                backgroundColor = isHighlighted ? .modifierKey : .characterKey
            case .modifier:
                backgroundColor = isHighlighted ? .characterKey : .modifierKey
            case .prominent:
                backgroundColor = isHighlighted ? .characterKey : .systemBlue
            }
        case .grid:
            switch style {
            case .character:
                backgroundColor = isHighlighted ? .gridHighlightedKey : .gridCharacterKey
            case .modifier:
                backgroundColor = isHighlighted ? .gridHighlightedKey : .gridModifierKey
            case .prominent:
                backgroundColor = isHighlighted ? .gridHighlightedKey : .systemBlue
            }
        }
        let foreground: UIColor = style == .prominent && !isHighlighted ? .white : .label
        label.textColor = foreground
        secondaryLabel.textColor = style == .prominent && !isHighlighted ? .white : .secondaryLabel
        imageView.tintColor = foreground
    }
}

extension UIColor {
    /// Keyboard extensions ignore touches on fully transparent pixels.
    static let hitTestClear = UIColor(white: 1, alpha: 0.001)

    static let characterKey = UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(white: 0.42, alpha: 1) : .white
    }

    static let modifierKey = UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(white: 0.27, alpha: 1)
            : UIColor(red: 0.67, green: 0.69, blue: 0.73, alpha: 1)
    }

    static let gridCharacterKey = UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.12) : UIColor(white: 1, alpha: 0.78)
    }

    static let gridModifierKey = UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.04) : UIColor(white: 0, alpha: 0.05)
    }

    static let gridHighlightedKey = UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.25) : UIColor(white: 0, alpha: 0.14)
    }

    static let gridHairline = UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.09) : UIColor(white: 0, alpha: 0.08)
    }
}
