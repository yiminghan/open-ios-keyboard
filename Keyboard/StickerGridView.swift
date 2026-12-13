import KeyboardCore
import UIKit

final class StickerGridView: UIView, UICollectionViewDataSource, UICollectionViewDelegate {
    private struct Section {
        let category: StickerCategory
        let items: [StickerItem]
    }

    var languageID: String = "en" {
        didSet {
            guard languageID != oldValue else { return }
            reloadStickers()
        }
    }

    var isCompactHeight = false {
        didSet {
            guard isCompactHeight != oldValue else { return }
            gridLayout.rowCount = isCompactHeight ? 1 : 2
            gridLayout.invalidateLayout()
            setNeedsLayout()
        }
    }

    var onSelectSticker: ((StickerItem) -> Void)?

    private let store: StickerStore
    private let renderer: StickerRenderer
    private var sections: [Section] = []
    private let gridLayout = HorizontalStickerGridLayout()
    private let collectionView: UICollectionView
    private let categoryStrip = StickerCategoryStrip()
    private let toastContainer = UIView()
    private let toastLabel = UILabel()
    private var toastWorkItem: DispatchWorkItem?
    private var isProgrammaticScroll = false
    private var lastBoundsSize: CGSize = .zero

    init(store: StickerStore = .shared(), renderer: StickerRenderer? = nil) {
        self.store = store
        self.renderer = renderer ?? .shared
        self.collectionView = UICollectionView(frame: .zero, collectionViewLayout: gridLayout)
        super.init(frame: .zero)
        backgroundColor = .hitTestClear

        collectionView.backgroundColor = .clear
        collectionView.showsHorizontalScrollIndicator = false
        collectionView.showsVerticalScrollIndicator = false
        collectionView.alwaysBounceHorizontal = true
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.register(StickerCell.self, forCellWithReuseIdentifier: StickerCell.reuseIdentifier)
        collectionView.register(
            StickerSectionHeaderView.self,
            forSupplementaryViewOfKind: HorizontalStickerGridLayout.headerElementKind,
            withReuseIdentifier: StickerSectionHeaderView.reuseIdentifier
        )
        if #available(iOS 26.0, *) {
            collectionView.topEdgeEffect.isHidden = true
            collectionView.bottomEdgeEffect.isHidden = true
            collectionView.leftEdgeEffect.isHidden = true
            collectionView.rightEdgeEffect.isHidden = true
        }
        addSubview(collectionView)

        categoryStrip.onSelectCategory = { [weak self] category in
            self?.scrollToCategory(category, animated: true)
        }
        addSubview(categoryStrip)

        toastContainer.backgroundColor = UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(white: 0.18, alpha: 0.94)
                : UIColor(white: 0.12, alpha: 0.88)
        }
        toastContainer.layer.cornerCurve = .continuous
        toastContainer.isUserInteractionEnabled = false
        toastContainer.alpha = 0
        toastContainer.isHidden = true
        addSubview(toastContainer)

        toastLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        toastLabel.textColor = .white
        toastLabel.textAlignment = .center
        toastContainer.addSubview(toastLabel)

        reloadStickers()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func reloadStickers() {
        var built: [Section] = []
        let customRecords = store.list()
        if !customRecords.isEmpty {
            built.append(Section(category: .custom, items: customRecords.map(StickerItem.custom)))
        }
        built.append(Section(category: .emojiStickers, items: BuiltInStickers.emojiStickers))
        sections = built

        categoryStrip.languageID = languageID
        categoryStrip.categories = sections.map(\.category)
        if let first = sections.first?.category, !sections.contains(where: { $0.category == categoryStrip.selectedCategory }) {
            categoryStrip.selectedCategory = first
        }
        gridLayout.invalidateLayout()
        collectionView.reloadData()
    }

    func showToast(_ message: String) {
        toastWorkItem?.cancel()
        toastLabel.text = message
        toastContainer.isHidden = false
        setNeedsLayout()
        layoutIfNeeded()

        UIView.animate(withDuration: 0.18) {
            self.toastContainer.alpha = 1
        }

        let workItem = DispatchWorkItem { [weak self] in
            guard let self else { return }
            UIView.animate(withDuration: 0.25) {
                self.toastContainer.alpha = 0
            } completion: { _ in
                if self.toastContainer.alpha == 0 {
                    self.toastContainer.isHidden = true
                }
            }
        }
        toastWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8, execute: workItem)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let stripHeight: CGFloat = isCompactHeight ? 28 : 34
        let topPad: CGFloat = isCompactHeight ? 4 : 6
        let gap: CGFloat = isCompactHeight ? 4 : 6

        let stripY = max(topPad, bounds.height - stripHeight)
        categoryStrip.frame = CGRect(x: 0, y: stripY, width: bounds.width, height: stripHeight)
        collectionView.frame = CGRect(
            x: 0,
            y: topPad,
            width: bounds.width,
            height: max(0, stripY - topPad - gap)
        )

        if !toastContainer.isHidden {
            let textSize = toastLabel.intrinsicContentSize
            let toastW = min(bounds.width - 24, ceil(textSize.width) + 28)
            let toastH: CGFloat = 32
            toastContainer.frame = CGRect(
                x: (bounds.width - toastW) / 2,
                y: max(8, collectionView.frame.maxY - toastH - 8),
                width: toastW,
                height: toastH
            )
            toastContainer.layer.cornerRadius = toastH / 2
            toastLabel.frame = toastContainer.bounds.insetBy(dx: 12, dy: 0)
        }

        if bounds.size != lastBoundsSize {
            lastBoundsSize = bounds.size
            gridLayout.invalidateLayout()
        }
    }

    private func scrollToCategory(_ category: StickerCategory, animated: Bool) {
        guard let sectionIndex = sections.firstIndex(where: { $0.category == category }) else { return }
        collectionView.layoutIfNeeded()
        let targetX = gridLayout.originX(forSection: sectionIndex)
        let maxX = max(0, collectionView.contentSize.width - collectionView.bounds.width)
        let clampedX = min(max(0, targetX), maxX)
        isProgrammaticScroll = true
        collectionView.setContentOffset(CGPoint(x: clampedX, y: 0), animated: animated)
        categoryStrip.selectedCategory = category
        if !animated {
            isProgrammaticScroll = false
        }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard !isProgrammaticScroll else { return }
        if let section = gridLayout.sectionIndex(atOffsetX: scrollView.contentOffset.x + 28),
           sections.indices.contains(section) {
            categoryStrip.selectedCategory = sections[section].category
        }
    }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        isProgrammaticScroll = false
    }

    // MARK: - UICollectionViewDataSource & Delegate

    func numberOfSections(in collectionView: UICollectionView) -> Int {
        sections.count
    }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        sections[section].items.count
    }

    func collectionView(
        _ collectionView: UICollectionView,
        cellForItemAt indexPath: IndexPath
    ) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(
            withReuseIdentifier: StickerCell.reuseIdentifier,
            for: indexPath
        )
        if let cell = cell as? StickerCell,
           sections.indices.contains(indexPath.section),
           sections[indexPath.section].items.indices.contains(indexPath.item) {
            let item = sections[indexPath.section].items[indexPath.item]
            cell.configure(
                image: renderer.thumbnail(for: item, pointSize: 74),
                accessibilityLabel: item.accessibilityLabel
            )
        }
        return cell
    }

    func collectionView(
        _ collectionView: UICollectionView,
        viewForSupplementaryElementOfKind kind: String,
        at indexPath: IndexPath
    ) -> UICollectionReusableView {
        let header = collectionView.dequeueReusableSupplementaryView(
            ofKind: kind,
            withReuseIdentifier: StickerSectionHeaderView.reuseIdentifier,
            for: indexPath
        )
        if let header = header as? StickerSectionHeaderView, sections.indices.contains(indexPath.section) {
            header.title = sections[indexPath.section].category.title(forLanguage: languageID).uppercased()
        }
        return header
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard sections.indices.contains(indexPath.section),
              sections[indexPath.section].items.indices.contains(indexPath.item) else { return }
        onSelectSticker?(sections[indexPath.section].items[indexPath.item])
    }
}

// MARK: - Horizontal 2-Row Die-Cut Sticker Grid Layout

private final class HorizontalStickerGridLayout: UICollectionViewLayout {
    static let headerElementKind = "stickerSectionHeader"

    var rowCount: Int = 2

    private struct SectionMetrics {
        let itemCount: Int
        let columnCount: Int
        let minX: CGFloat
        let width: CGFloat
        let cellWidth: CGFloat
    }

    private let edgeInset: CGFloat = 10
    private let sectionSpacing: CGFloat = 18
    private let headerHeight: CGFloat = 18
    private let itemGap: CGFloat = 6

    private var sectionMetrics: [SectionMetrics] = []
    private var cellHeight: CGFloat = 76
    private var contentWidth: CGFloat = 0

    override func prepare() {
        super.prepare()
        guard let collectionView else { return }
        let rows = max(1, rowCount)
        let gridHeight = max(1, collectionView.bounds.height - headerHeight)
        cellHeight = floor((gridHeight - itemGap * CGFloat(rows - 1)) / CGFloat(rows))

        var metrics: [SectionMetrics] = []
        var x = edgeInset
        for section in 0..<collectionView.numberOfSections {
            let count = collectionView.numberOfItems(inSection: section)
            let cellWidth = max(68, cellHeight + 4)
            let cols = count > 0 ? (count + rows - 1) / rows : 0
            let rawWidth = cols > 0 ? CGFloat(cols) * cellWidth + CGFloat(max(0, cols - 1)) * itemGap : 0
            let width = count > 0 ? max(rawWidth, 120) : 0
            metrics.append(SectionMetrics(itemCount: count, columnCount: cols, minX: x, width: width, cellWidth: cellWidth))
            if count > 0 {
                x += width + sectionSpacing
            }
        }
        sectionMetrics = metrics
        contentWidth = max(collectionView.bounds.width, x - sectionSpacing + edgeInset)
    }

    override var collectionViewContentSize: CGSize {
        guard let collectionView else { return .zero }
        return CGSize(width: contentWidth, height: collectionView.bounds.height)
    }

    func originX(forSection section: Int) -> CGFloat {
        guard sectionMetrics.indices.contains(section) else { return 0 }
        return max(0, sectionMetrics[section].minX - edgeInset)
    }

    func sectionIndex(atOffsetX x: CGFloat) -> Int? {
        for (index, metric) in sectionMetrics.enumerated() where metric.itemCount > 0 {
            if x < metric.minX + metric.width + sectionSpacing / 2 {
                return index
            }
        }
        return sectionMetrics.lastIndex { $0.itemCount > 0 }
    }

    override func layoutAttributesForElements(in rect: CGRect) -> [UICollectionViewLayoutAttributes]? {
        guard !sectionMetrics.isEmpty else { return nil }
        let rows = max(1, rowCount)
        var attributes: [UICollectionViewLayoutAttributes] = []

        for (section, metric) in sectionMetrics.enumerated() where metric.itemCount > 0 {
            if metric.minX + metric.width < rect.minX || metric.minX > rect.maxX { continue }

            if let headerAttr = layoutAttributesForSupplementaryView(
                ofKind: Self.headerElementKind,
                at: IndexPath(item: 0, section: section)
            ) {
                attributes.append(headerAttr)
            }

            let step = metric.cellWidth + itemGap
            let firstCol = max(0, Int(floor((rect.minX - metric.minX) / step)))
            let lastCol = min(metric.columnCount - 1, Int(ceil((rect.maxX - metric.minX) / step)))
            guard firstCol <= lastCol else { continue }

            for col in firstCol...lastCol {
                let start = col * rows
                let end = min(metric.itemCount, start + rows)
                for item in start..<end {
                    if let attr = layoutAttributesForItem(at: IndexPath(item: item, section: section)) {
                        attributes.append(attr)
                    }
                }
            }
        }
        return attributes
    }

    override func layoutAttributesForItem(at indexPath: IndexPath) -> UICollectionViewLayoutAttributes? {
        guard sectionMetrics.indices.contains(indexPath.section) else { return nil }
        let rows = max(1, rowCount)
        let metric = sectionMetrics[indexPath.section]
        let col = indexPath.item / rows
        let row = indexPath.item % rows
        let attr = UICollectionViewLayoutAttributes(forCellWith: indexPath)
        attr.frame = CGRect(
            x: metric.minX + CGFloat(col) * (metric.cellWidth + itemGap),
            y: headerHeight + CGFloat(row) * (cellHeight + itemGap),
            width: metric.cellWidth,
            height: cellHeight
        )
        return attr
    }

    override func layoutAttributesForSupplementaryView(
        ofKind elementKind: String,
        at indexPath: IndexPath
    ) -> UICollectionViewLayoutAttributes? {
        guard elementKind == Self.headerElementKind,
              let collectionView,
              sectionMetrics.indices.contains(indexPath.section)
        else { return nil }
        let metric = sectionMetrics[indexPath.section]
        let headerWidth = min(metric.width, 200)
        let stickyX = max(
            metric.minX,
            min(collectionView.contentOffset.x + edgeInset, metric.minX + metric.width - headerWidth)
        )
        let attr = UICollectionViewLayoutAttributes(forSupplementaryViewOfKind: elementKind, with: indexPath)
        attr.frame = CGRect(x: stickyX, y: 0, width: headerWidth, height: headerHeight)
        attr.zIndex = 2
        return attr
    }

    override func shouldInvalidateLayout(forBoundsChange newBounds: CGRect) -> Bool {
        true
    }
}

private final class StickerCell: UICollectionViewCell {
    static let reuseIdentifier = "stickerCell"

    private let imageView = UIImageView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        imageView.contentMode = .scaleAspectFit
        contentView.addSubview(imageView)
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(image: UIImage?, accessibilityLabel: String) {
        imageView.image = image
        self.accessibilityLabel = accessibilityLabel
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        imageView.frame = contentView.bounds.insetBy(dx: 2, dy: 2)
    }

    override var isHighlighted: Bool {
        didSet {
            UIView.animate(withDuration: 0.12) {
                self.contentView.transform = self.isHighlighted
                    ? CGAffineTransform(scaleX: 0.9, y: 0.9)
                    : .identity
            }
        }
    }
}

private final class StickerSectionHeaderView: UICollectionReusableView {
    static let reuseIdentifier = "stickerSectionHeader"

    var title: String? {
        get { label.text }
        set { label.text = newValue }
    }

    private let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        label.font = .systemFont(ofSize: 11, weight: .semibold)
        label.textColor = .secondaryLabel
        label.lineBreakMode = .byTruncatingTail
        addSubview(label)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        label.frame = CGRect(x: 4, y: 0, width: max(0, bounds.width - 8), height: bounds.height)
    }
}

private final class StickerCategoryStrip: UIView, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
    var languageID: String = "en" {
        didSet {
            guard languageID != oldValue else { return }
            collectionView.reloadData()
        }
    }

    var categories: [StickerCategory] = [] {
        didSet {
            guard categories != oldValue else { return }
            collectionView.reloadData()
        }
    }

    var selectedCategory: StickerCategory = .emojiStickers {
        didSet {
            guard selectedCategory != oldValue else { return }
            updateSelection()
        }
    }

    var onSelectCategory: ((StickerCategory) -> Void)?

    private let collectionView: UICollectionView

    override init(frame: CGRect) {
        let flow = UICollectionViewFlowLayout()
        flow.scrollDirection = .horizontal
        flow.minimumLineSpacing = 6
        flow.minimumInteritemSpacing = 6
        flow.sectionInset = UIEdgeInsets(top: 0, left: 10, bottom: 0, right: 10)
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: flow)
        super.init(frame: frame)
        backgroundColor = .hitTestClear

        collectionView.backgroundColor = .clear
        collectionView.showsHorizontalScrollIndicator = false
        collectionView.alwaysBounceHorizontal = true
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.register(StickerCategoryPillCell.self, forCellWithReuseIdentifier: StickerCategoryPillCell.reuseIdentifier)
        if #available(iOS 26.0, *) {
            collectionView.topEdgeEffect.isHidden = true
            collectionView.bottomEdgeEffect.isHidden = true
            collectionView.leftEdgeEffect.isHidden = true
            collectionView.rightEdgeEffect.isHidden = true
        }
        addSubview(collectionView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        collectionView.frame = bounds
    }

    private func updateSelection() {
        for cell in collectionView.visibleCells {
            if let pillCell = cell as? StickerCategoryPillCell,
               let indexPath = collectionView.indexPath(for: cell),
               categories.indices.contains(indexPath.item) {
                pillCell.setActive(categories[indexPath.item] == selectedCategory)
            }
        }
    }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        categories.count
    }

    func collectionView(
        _ collectionView: UICollectionView,
        cellForItemAt indexPath: IndexPath
    ) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(
            withReuseIdentifier: StickerCategoryPillCell.reuseIdentifier,
            for: indexPath
        )
        if let cell = cell as? StickerCategoryPillCell, categories.indices.contains(indexPath.item) {
            let category = categories[indexPath.item]
            cell.configure(
                title: category.title(forLanguage: languageID),
                isActive: category == selectedCategory
            )
        }
        return cell
    }

    func collectionView(
        _ collectionView: UICollectionView,
        layout collectionViewLayout: UICollectionViewLayout,
        sizeForItemAt indexPath: IndexPath
    ) -> CGSize {
        guard categories.indices.contains(indexPath.item) else { return .zero }
        let title = categories[indexPath.item].title(forLanguage: languageID)
        let font = UIFont.systemFont(ofSize: 12, weight: .semibold)
        let width = ceil((title as NSString).size(withAttributes: [.font: font]).width) + 22
        return CGSize(width: max(68, width), height: max(24, bounds.height - 4))
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard categories.indices.contains(indexPath.item) else { return }
        let category = categories[indexPath.item]
        selectedCategory = category
        onSelectCategory?(category)
    }
}

private final class StickerCategoryPillCell: UICollectionViewCell {
    static let reuseIdentifier = "stickerCategoryPill"

    private let pillView = UIView()
    private let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        pillView.layer.cornerCurve = .continuous
        contentView.addSubview(pillView)

        label.font = .systemFont(ofSize: 12, weight: .semibold)
        label.textAlignment = .center
        contentView.addSubview(label)

        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(title: String, isActive: Bool) {
        label.text = title
        accessibilityLabel = title
        setActive(isActive)
    }

    func setActive(_ active: Bool) {
        pillView.backgroundColor = active ? .emojiSelectionPill : .clear
        label.textColor = active ? .label : .secondaryLabel
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        pillView.frame = contentView.bounds
        pillView.layer.cornerRadius = contentView.bounds.height / 2
        label.frame = contentView.bounds.insetBy(dx: 8, dy: 0)
    }
}
