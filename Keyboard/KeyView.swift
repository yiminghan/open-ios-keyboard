import UIKit

/// Draws one key. It takes no touches itself: `KeyboardView` tracks them for
/// the whole keyboard and tells each key when to highlight.
final class KeyView: UIView {
    enum Style {
        /// A key that types a character.
        case character
        /// Shift, backspace, page switches and the like.
        case modifier
        /// A return key with a specific action, such as "search".
        case prominent
    }

    enum Content: Equatable {
        case text(String, size: CGFloat)
        case symbol(String)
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

    /// A small second label above the main one, such as the digit on a 9-key
    /// pad's letter keys.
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

    private let label = UILabel()
    private let secondaryLabel = UILabel()
    private let imageView = UIImageView()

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
        addSubview(label)
        addSubview(secondaryLabel)
        addSubview(imageView)
        updateColors()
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
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: layer.cornerRadius).cgPath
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
        switch style {
        case .character:
            backgroundColor = isHighlighted ? .modifierKey : .characterKey
        case .modifier:
            backgroundColor = isHighlighted ? .characterKey : .modifierKey
        case .prominent:
            backgroundColor = isHighlighted ? .characterKey : .systemBlue
        }
        let foreground: UIColor = style == .prominent && !isHighlighted ? .white : .label
        label.textColor = foreground
        secondaryLabel.textColor = style == .prominent && !isHighlighted ? .white : .secondaryLabel
        imageView.tintColor = foreground
    }
}

extension UIColor {
    static let characterKey = UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(white: 0.42, alpha: 1) : .white
    }

    static let modifierKey = UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(white: 0.27, alpha: 1)
            : UIColor(red: 0.67, green: 0.69, blue: 0.73, alpha: 1)
    }
}
