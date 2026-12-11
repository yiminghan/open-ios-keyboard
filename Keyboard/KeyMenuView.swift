import UIKit

struct KeyMenuItem {
    var title: String
    /// Trailing SF Symbol name.
    var symbolName: String?
    var isSelected = false
    var hasSeparatorAbove = false
    var action: () -> Void
}

/// A popup list shown above a held key. The owner routes touches to it.
final class KeyMenuView: UIView {
    var items: [KeyMenuItem] = [] {
        didSet { rebuildRows() }
    }

    var highlightedIndex: Int? {
        didSet {
            guard highlightedIndex != oldValue else { return }
            for (index, row) in rows.enumerated() {
                row.isHighlighted = index == highlightedIndex
            }
        }
    }

    private static let rowHeight: CGFloat = 44
    private static let minimumWidth: CGFloat = 220

    private let rowContainer = UIView()
    private var rows: [RowView] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.28
        layer.shadowRadius = 14
        layer.shadowOffset = CGSize(width: 0, height: 4)
        rowContainer.backgroundColor = .keyMenuFill
        rowContainer.layer.cornerRadius = 13
        rowContainer.layer.cornerCurve = .continuous
        rowContainer.clipsToBounds = true
        addSubview(rowContainer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func preferredSize(maxWidth: CGFloat) -> CGSize {
        let contentWidth = rows.map(\.preferredWidth).max() ?? 0
        return CGSize(
            width: min(max(contentWidth, Self.minimumWidth), maxWidth),
            height: Self.rowHeight * CGFloat(rows.count)
        )
    }

    func index(at point: CGPoint) -> Int? {
        guard bounds.contains(point) else { return nil }
        let index = Int(point.y / Self.rowHeight)
        return rows.indices.contains(index) ? index : nil
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        rowContainer.frame = bounds
        for (index, row) in rows.enumerated() {
            row.frame = CGRect(
                x: 0,
                y: CGFloat(index) * Self.rowHeight,
                width: bounds.width,
                height: Self.rowHeight
            )
        }
    }

    private func rebuildRows() {
        rows.forEach { $0.removeFromSuperview() }
        rows = items.map(RowView.init)
        rows.forEach(rowContainer.addSubview)
        highlightedIndex = nil
        setNeedsLayout()
    }
}

private final class RowView: UIView {
    var isHighlighted = false {
        didSet { updateColors() }
    }

    private static let sideInset: CGFloat = 14
    private static let iconWidth: CGFloat = 20
    private static let iconSpacing: CGFloat = 8
    private static let titleFont = UIFont.systemFont(ofSize: 17)

    private let checkmark = UIImageView()
    private let titleLabel = UILabel()
    private let trailingIcon = UIImageView()
    private let separator = UIView()

    init(item: KeyMenuItem) {
        super.init(frame: .zero)
        let symbolConfiguration = UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
        checkmark.image = UIImage(systemName: "checkmark", withConfiguration: symbolConfiguration)
        checkmark.contentMode = .center
        checkmark.isHidden = !item.isSelected
        titleLabel.text = item.title
        titleLabel.font = Self.titleFont
        titleLabel.lineBreakMode = .byTruncatingTail
        trailingIcon.image = item.symbolName.flatMap {
            UIImage(systemName: $0, withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .regular))
        }
        trailingIcon.contentMode = .center
        separator.backgroundColor = .separator
        separator.isHidden = !item.hasSeparatorAbove
        [checkmark, titleLabel, trailingIcon, separator].forEach(addSubview)
        updateColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    var preferredWidth: CGFloat {
        let titleWidth = ceil(titleLabel.intrinsicContentSize.width)
        return 2 * Self.sideInset + 2 * (Self.iconWidth + Self.iconSpacing) + titleWidth
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let titleMinX = Self.sideInset + Self.iconWidth + Self.iconSpacing
        let trailingMinX = bounds.width - Self.sideInset - Self.iconWidth
        checkmark.frame = CGRect(x: Self.sideInset, y: 0, width: Self.iconWidth, height: bounds.height)
        titleLabel.frame = CGRect(
            x: titleMinX,
            y: 0,
            width: max(0, trailingMinX - Self.iconSpacing - titleMinX),
            height: bounds.height
        )
        trailingIcon.frame = CGRect(x: trailingMinX, y: 0, width: Self.iconWidth, height: bounds.height)
        let hairline = 1 / max(traitCollection.displayScale, 1)
        separator.frame = CGRect(x: 0, y: 0, width: bounds.width, height: hairline)
    }

    private func updateColors() {
        backgroundColor = isHighlighted ? .systemBlue : .clear
        let foreground: UIColor = isHighlighted ? .white : .label
        titleLabel.textColor = foreground
        checkmark.tintColor = foreground
        trailingIcon.tintColor = isHighlighted ? .white : .secondaryLabel
    }
}

private extension UIColor {
    static let keyMenuFill = UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(white: 0.21, alpha: 1) : .white
    }
}
