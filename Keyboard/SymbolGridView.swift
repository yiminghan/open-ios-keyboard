import KeyboardCore
import UIKit

final class SymbolGridView: UIView, UICollectionViewDataSource, UICollectionViewDelegate {
    var keycapStyle: GridKeycapStyle? {
        didSet {
            guard keycapStyle != oldValue else { return }
            backgroundColor = keycapStyle == nil ? .gridCharacterKey : .clear
            collectionView.reloadData()
        }
    }

    var symbols: [String] = [] {
        didSet {
            guard symbols != oldValue else { return }
            collectionView.reloadData()
            collectionView.contentOffset = .zero
        }
    }

    var columnCount: Int = 3 {
        didSet {
            guard columnCount != oldValue else { return }
            gridLayout.columnCount = columnCount
            gridLayout.invalidateLayout()
        }
    }

    var visibleRowCount: Int = 4 {
        didSet {
            guard visibleRowCount != oldValue else { return }
            gridLayout.visibleRowCount = visibleRowCount
            gridLayout.invalidateLayout()
        }
    }

    var showsLeadingDivider = false {
        didSet {
            guard showsLeadingDivider != oldValue else { return }
            setNeedsLayout()
        }
    }

    var showsTopDivider = false {
        didSet {
            guard showsTopDivider != oldValue else { return }
            setNeedsLayout()
        }
    }

    var onSelect: ((String) -> Void)?

    private let gridLayout = SymbolGridLayout()
    private let collectionContainer = UIView()
    private let collectionView: UICollectionView
    private let bottomFadeMask = CAGradientLayer()
    private let moreIndicator = UIImageView()
    private let topDivider = UIView()
    private let leadingDivider = UIView()
    private var lastBoundsSize: CGSize = .zero

    override init(frame: CGRect) {
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: gridLayout)
        super.init(frame: frame)
        backgroundColor = .gridCharacterKey
        clipsToBounds = true

        collectionView.backgroundColor = .clear
        collectionView.showsVerticalScrollIndicator = false
        collectionView.alwaysBounceVertical = true
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.register(SymbolCell.self, forCellWithReuseIdentifier: SymbolCell.reuseIdentifier)
        if #available(iOS 26.0, *) {
            collectionView.topEdgeEffect.isHidden = true
            collectionView.bottomEdgeEffect.isHidden = true
        }
        collectionContainer.backgroundColor = .clear
        collectionContainer.addSubview(collectionView)
        addSubview(collectionContainer)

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

        topDivider.backgroundColor = .gridHairline
        topDivider.isUserInteractionEnabled = false
        leadingDivider.backgroundColor = .gridHairline
        leadingDivider.isUserInteractionEnabled = false
        addSubview(topDivider)
        addSubview(leadingDivider)

        registerForTraitChanges([UITraitDisplayScale.self]) { (self: Self, _) in
            self.gridLayout.displayScale = self.traitCollection.displayScale
            self.setNeedsLayout()
            self.gridLayout.invalidateLayout()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        gridLayout.displayScale = traitCollection.displayScale
        collectionContainer.frame = bounds
        collectionView.frame = collectionContainer.bounds
        let hairline = 1 / max(traitCollection.displayScale, 1)
        topDivider.isHidden = !showsTopDivider
        leadingDivider.isHidden = !showsLeadingDivider
        let topInset = showsTopDivider ? hairline : 0
        topDivider.frame = CGRect(x: 0, y: 0, width: bounds.width, height: hairline)
        leadingDivider.frame = CGRect(x: 0, y: topInset, width: hairline, height: max(0, bounds.height - topInset))
        if bounds.size != lastBoundsSize {
            lastBoundsSize = bounds.size
            gridLayout.invalidateLayout()
        }
        collectionView.layoutIfNeeded()
        updateBottomFadeMask()
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        updateBottomFadeMask()
    }

    private func updateBottomFadeMask() {
        let width = collectionContainer.bounds.width
        let height = collectionContainer.bounds.height
        let contentHeight = gridLayout.collectionViewContentSize.height
        let hasMoreBelow = height > 0
            && contentHeight > height + 2
            && collectionView.contentOffset.y + height < contentHeight - 2
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if hasMoreBelow {
            let fadeStart = max(0, (height - 16) / height)
            bottomFadeMask.frame = CGRect(x: 0, y: 0, width: width, height: height)
            bottomFadeMask.locations = [0, NSNumber(value: Double(fadeStart)), 1]
            collectionContainer.layer.mask = bottomFadeMask
        } else {
            collectionContainer.layer.mask = nil
        }
        CATransaction.commit()
        moreIndicator.isHidden = !hasMoreBelow
        moreIndicator.frame = CGRect(x: 0, y: max(0, height - 12), width: width, height: 10)
    }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        symbols.count
    }

    func collectionView(
        _ collectionView: UICollectionView,
        cellForItemAt indexPath: IndexPath
    ) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: SymbolCell.reuseIdentifier, for: indexPath)
        if let cell = cell as? SymbolCell, symbols.indices.contains(indexPath.item) {
            let symbol = symbols[indexPath.item]
            let columns = max(1, columnCount)
            cell.configure(symbol: symbol, style: keycapStyle)
            cell.showsLeadingDivider = keycapStyle == nil && indexPath.item % columns > 0
            cell.showsTopDivider = keycapStyle == nil && indexPath.item >= columns
        }
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard symbols.indices.contains(indexPath.item) else { return }
        onSelect?(symbols[indexPath.item])
    }
}

private final class SymbolGridLayout: UICollectionViewLayout {
    var columnCount: Int = 3
    var visibleRowCount: Int = 4
    var displayScale: CGFloat = 1

    private var itemCount = 0
    private var contentHeight: CGFloat = 0

    override func prepare() {
        super.prepare()
        guard let collectionView else { return }
        itemCount = collectionView.numberOfItems(inSection: 0)
        let columns = max(1, columnCount)
        let totalRows = (itemCount + columns - 1) / columns
        let rows = max(1, visibleRowCount)
        contentHeight = snap(CGFloat(totalRows) * collectionView.bounds.height / CGFloat(rows))
    }

    override var collectionViewContentSize: CGSize {
        guard let collectionView else { return .zero }
        return CGSize(width: collectionView.bounds.width, height: contentHeight)
    }

    override func layoutAttributesForElements(in rect: CGRect) -> [UICollectionViewLayoutAttributes]? {
        guard let collectionView, itemCount > 0, collectionView.bounds.height > 0 else { return nil }
        let columns = max(1, columnCount)
        let rows = max(1, visibleRowCount)
        let rowHeight = collectionView.bounds.height / CGFloat(rows)
        let totalRows = (itemCount + columns - 1) / columns
        let firstRow = max(0, Int(floor(rect.minY / rowHeight)))
        let lastRow = min(totalRows - 1, Int(ceil(rect.maxY / rowHeight)))
        guard firstRow <= lastRow else { return [] }

        var attributes: [UICollectionViewLayoutAttributes] = []
        for row in firstRow...lastRow {
            let start = row * columns
            let end = min(itemCount, start + columns)
            for item in start..<end {
                if let attr = layoutAttributesForItem(at: IndexPath(item: item, section: 0)) {
                    attributes.append(attr)
                }
            }
        }
        return attributes
    }

    override func layoutAttributesForItem(at indexPath: IndexPath) -> UICollectionViewLayoutAttributes? {
        guard let collectionView else { return nil }
        let columns = max(1, columnCount)
        let rows = max(1, visibleRowCount)
        let column = indexPath.item % columns
        let row = indexPath.item / columns
        let left = snap(CGFloat(column) * collectionView.bounds.width / CGFloat(columns))
        let right = snap(CGFloat(column + 1) * collectionView.bounds.width / CGFloat(columns))
        let top = snap(CGFloat(row) * collectionView.bounds.height / CGFloat(rows))
        let bottom = snap(CGFloat(row + 1) * collectionView.bounds.height / CGFloat(rows))
        let attr = UICollectionViewLayoutAttributes(forCellWith: indexPath)
        attr.frame = CGRect(x: left, y: top, width: max(1, right - left), height: max(1, bottom - top))
        return attr
    }

    override func shouldInvalidateLayout(forBoundsChange newBounds: CGRect) -> Bool {
        guard let collectionView else { return false }
        return newBounds.size != collectionView.bounds.size
    }

    private func snap(_ value: CGFloat) -> CGFloat {
        let scale = max(displayScale, 1)
        return (value * scale).rounded() / scale
    }
}

private final class SymbolCell: UICollectionViewCell {
    static let reuseIdentifier = "symbol"

    private static let cjkPunctuationMarks: Set<String> = [
        "，", "。", "？", "！", "、", "：", "；", "……", "…", "～", "“", "”", "‘", "’", "（", "）", "《", "》", "【", "】", "—", "·",
    ]

    let label = UILabel()
    private var opticalOffset: CGPoint = .zero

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

    private let topDivider = UIView()
    private let leadingDivider = UIView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.backgroundColor = .clear

        label.textAlignment = .center
        label.font = .systemFont(ofSize: 22)
        label.textColor = .label
        contentView.addSubview(label)

        topDivider.backgroundColor = .gridHairline
        topDivider.isUserInteractionEnabled = false
        leadingDivider.backgroundColor = .gridHairline
        leadingDivider.isUserInteractionEnabled = false
        contentView.addSubview(topDivider)
        contentView.addSubview(leadingDivider)

        isAccessibilityElement = true
        accessibilityTraits = .keyboardKey

        registerForTraitChanges([UITraitDisplayScale.self]) { (self: Self, _) in
            self.setNeedsLayout()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private var keycap: KeyView?
    private var keycapStyle: GridKeycapStyle?

    func configure(symbol: String, style: GridKeycapStyle?) {
        if style != keycapStyle {
            keycapStyle = style
            keycap?.removeFromSuperview()
            keycap = style?.install(in: contentView)
            label.isHidden = keycap != nil
        }
        accessibilityLabel = symbol
        if let keycap {
            keycap.content = .text(symbol, size: 22)
            keycap.centersByGlyphBounds = true
            keycap.isHighlighted = isHighlighted
            return
        }
        let isCJKPunct = Self.cjkPunctuationMarks.contains(symbol)
        let font: UIFont = isCJKPunct ? KeyView.cjkPunctuationFont(ofSize: 22) : .systemFont(ofSize: 22)
        label.font = font
        label.text = symbol
        // Optically center every symbol (both CJK and Latin marks like @, +, -, :) consistently.
        opticalOffset = KeyView.opticalGlyphCenterOffset(for: symbol, font: font)
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        label.frame = contentView.bounds.offsetBy(dx: opticalOffset.x, dy: opticalOffset.y)
        let hairline = 1 / max(traitCollection.displayScale, 1)
        topDivider.isHidden = !showsTopDivider
        leadingDivider.isHidden = !showsLeadingDivider
        let topInset = showsTopDivider ? hairline : 0
        topDivider.frame = CGRect(x: 0, y: 0, width: contentView.bounds.width, height: hairline)
        leadingDivider.frame = CGRect(
            x: 0,
            y: topInset,
            width: hairline,
            height: max(0, contentView.bounds.height - topInset)
        )
    }

    override var isHighlighted: Bool {
        didSet {
            keycap?.isHighlighted = isHighlighted
            contentView.backgroundColor = isHighlighted && keycap == nil ? .gridHighlightedKey : .clear
        }
    }
}
