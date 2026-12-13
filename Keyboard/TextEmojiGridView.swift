import KeyboardCore
import UIKit

final class TextEmojiGridView: UIView, UICollectionViewDataSource, UICollectionViewDelegate {
    var languageID: String = "en" {
        didSet {
            guard languageID != oldValue else { return }
            categoryStrip.languageID = languageID
        }
    }

    var isCompactHeight = false {
        didSet {
            guard isCompactHeight != oldValue else { return }
            gridLayout.rowCount = isCompactHeight ? 3 : 4
            gridLayout.invalidateLayout()
            setNeedsLayout()
        }
    }

    var recentItems: [String] = [] {
        didSet {
            guard recentItems != oldValue else { return }
            rebuildSections(preservingScrollPosition: true)
        }
    }

    var onSelectTextEmoji: ((String) -> Void)?

    private let catalog: TextEmojiCatalog
    private var sections: [TextEmojiCatalog.Section] = []
    private let gridLayout = HorizontalKaomojiLayout()
    private let collectionView: UICollectionView
    private let categoryStrip = TextEmojiCategoryStrip()
    private var isProgrammaticScroll = false
    private var lastBoundsSize: CGSize = .zero

    init(catalog: TextEmojiCatalog = .shared) {
        self.catalog = catalog
        self.collectionView = UICollectionView(frame: .zero, collectionViewLayout: gridLayout)
        super.init(frame: .zero)
        backgroundColor = .hitTestClear

        gridLayout.itemTextProvider = { [weak self] indexPath in
            guard let self,
                  self.sections.indices.contains(indexPath.section),
                  self.sections[indexPath.section].items.indices.contains(indexPath.item)
            else { return "" }
            return self.sections[indexPath.section].items[indexPath.item]
        }

        collectionView.backgroundColor = .clear
        collectionView.showsHorizontalScrollIndicator = false
        collectionView.showsVerticalScrollIndicator = false
        collectionView.alwaysBounceHorizontal = true
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.register(KaomojiPillCell.self, forCellWithReuseIdentifier: KaomojiPillCell.reuseIdentifier)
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

        rebuildSections(preservingScrollPosition: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func resetToStart() {
        rebuildSections(preservingScrollPosition: false)
        collectionView.setContentOffset(.zero, animated: false)
        if let first = sections.first?.category {
            categoryStrip.selectedCategory = first
        }
    }

    private func rebuildSections(preservingScrollPosition: Bool) {
        let effectiveRecents = recentItems.isEmpty ? TextEmojiCatalog.defaultRecents : recentItems
        var built: [TextEmojiCatalog.Section] = [
            TextEmojiCatalog.Section(category: .recents, items: effectiveRecents)
        ]
        built.append(contentsOf: catalog.sections)
        sections = built
        categoryStrip.categories = sections.map(\.category)

        let savedOffset = collectionView.contentOffset
        gridLayout.invalidateLayout()
        collectionView.reloadData()
        if preservingScrollPosition {
            collectionView.layoutIfNeeded()
            let maxX = max(0, collectionView.contentSize.width - collectionView.bounds.width)
            collectionView.contentOffset = CGPoint(x: min(savedOffset.x, maxX), y: 0)
        } else if let first = sections.first?.category {
            categoryStrip.selectedCategory = first
        }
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

        if bounds.size != lastBoundsSize {
            lastBoundsSize = bounds.size
            gridLayout.invalidateLayout()
        }
    }

    private func scrollToCategory(_ category: TextEmojiCategory, animated: Bool) {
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
            withReuseIdentifier: KaomojiPillCell.reuseIdentifier,
            for: indexPath
        )
        if let cell = cell as? KaomojiPillCell,
           sections.indices.contains(indexPath.section),
           sections[indexPath.section].items.indices.contains(indexPath.item) {
            cell.configure(text: sections[indexPath.section].items[indexPath.item], compact: isCompactHeight)
        }
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard sections.indices.contains(indexPath.section),
              sections[indexPath.section].items.indices.contains(indexPath.item) else { return }
        onSelectTextEmoji?(sections[indexPath.section].items[indexPath.item])
    }
}

// MARK: - Variable-Width Multi-Row Horizontal Kaomoji Layout

private final class HorizontalKaomojiLayout: UICollectionViewLayout {
    var rowCount: Int = 4
    var itemTextProvider: ((IndexPath) -> String)?

    private struct SectionRange {
        let minX: CGFloat
        let maxX: CGFloat
    }

    private let edgeInset: CGFloat = 10
    private let horizontalSpacing: CGFloat = 8
    private let verticalSpacing: CGFloat = 8
    private let sectionSpacing: CGFloat = 18
    private let itemHorizontalPadding: CGFloat = 26
    private let minItemWidth: CGFloat = 68

    private var cachedAttributes: [UICollectionViewLayoutAttributes] = []
    private var sectionRanges: [SectionRange] = []
    private var contentWidth: CGFloat = 0

    override func prepare() {
        super.prepare()
        guard let collectionView else { return }
        cachedAttributes.removeAll(keepingCapacity: true)
        sectionRanges.removeAll(keepingCapacity: true)

        let rows = max(1, rowCount)
        let totalHeight = max(1, collectionView.bounds.height)
        let rowHeight = floor((totalHeight - verticalSpacing * CGFloat(rows - 1)) / CGFloat(rows))
        let font = UIFont.systemFont(ofSize: rowCount <= 3 ? 15 : 16, weight: .regular)
        let attrs: [NSAttributedString.Key: Any] = [.font: font]

        var sectionOriginX = edgeInset
        let sectionCount = collectionView.numberOfSections

        for section in 0..<sectionCount {
            let itemCount = collectionView.numberOfItems(inSection: section)
            guard itemCount > 0 else {
                sectionRanges.append(SectionRange(minX: sectionOriginX, maxX: sectionOriginX))
                continue
            }

            // Pack variable-width pills across rows by placing each item into the shortest row.
            var rowRightX = Array(repeating: sectionOriginX, count: rows)
            for item in 0..<itemCount {
                let indexPath = IndexPath(item: item, section: section)
                let text = itemTextProvider?(indexPath) ?? ""
                let measured = ceil((text as NSString).size(withAttributes: attrs).width)
                let width = max(minItemWidth, measured + itemHorizontalPadding)

                var chosenRow = 0
                var minX = rowRightX[0]
                for r in 1..<rows where rowRightX[r] < minX {
                    minX = rowRightX[r]
                    chosenRow = r
                }

                let y = CGFloat(chosenRow) * (rowHeight + verticalSpacing)
                let layoutAttr = UICollectionViewLayoutAttributes(forCellWith: indexPath)
                layoutAttr.frame = CGRect(x: minX, y: y, width: width, height: max(24, rowHeight))
                cachedAttributes.append(layoutAttr)

                rowRightX[chosenRow] = minX + width + horizontalSpacing
            }

            let sectionMaxX = max(sectionOriginX, (rowRightX.max() ?? sectionOriginX) - horizontalSpacing)
            sectionRanges.append(SectionRange(minX: sectionOriginX, maxX: sectionMaxX))
            sectionOriginX = sectionMaxX + sectionSpacing
        }

        contentWidth = max(collectionView.bounds.width, sectionOriginX - sectionSpacing + edgeInset)
    }

    override var collectionViewContentSize: CGSize {
        guard let collectionView else { return .zero }
        return CGSize(width: contentWidth, height: collectionView.bounds.height)
    }

    func originX(forSection section: Int) -> CGFloat {
        guard sectionRanges.indices.contains(section) else { return 0 }
        return max(0, sectionRanges[section].minX - edgeInset)
    }

    func sectionIndex(atOffsetX x: CGFloat) -> Int? {
        for (index, range) in sectionRanges.enumerated() where range.maxX > range.minX {
            if x < range.maxX + sectionSpacing / 2 {
                return index
            }
        }
        return sectionRanges.lastIndex { $0.maxX > $0.minX }
    }

    override func layoutAttributesForElements(in rect: CGRect) -> [UICollectionViewLayoutAttributes]? {
        cachedAttributes.filter { $0.frame.intersects(rect) }
    }

    override func layoutAttributesForItem(at indexPath: IndexPath) -> UICollectionViewLayoutAttributes? {
        cachedAttributes.first { $0.indexPath == indexPath }
    }

    override func shouldInvalidateLayout(forBoundsChange newBounds: CGRect) -> Bool {
        guard let collectionView else { return false }
        return newBounds.height != collectionView.bounds.height
    }
}

private final class KaomojiPillCell: UICollectionViewCell {
    static let reuseIdentifier = "kaomojiPill"

    private let pillView = UIView()
    private let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        pillView.layer.cornerRadius = 8
        pillView.layer.cornerCurve = .continuous
        pillView.backgroundColor = .emojiSearchBarFill
        contentView.addSubview(pillView)

        label.textAlignment = .center
        label.textColor = .label
        label.font = .systemFont(ofSize: 16, weight: .regular)
        contentView.addSubview(label)

        isAccessibilityElement = true
        accessibilityTraits = .keyboardKey
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(text: String, compact: Bool) {
        label.font = .systemFont(ofSize: compact ? 15 : 16, weight: .regular)
        label.text = text
        accessibilityLabel = text
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        pillView.frame = contentView.bounds
        label.frame = contentView.bounds.insetBy(dx: 8, dy: 0)
    }

    override var isHighlighted: Bool {
        didSet {
            pillView.backgroundColor = isHighlighted ? .emojiSelectionPill : .emojiSearchBarFill
        }
    }
}

// MARK: - Horizontal Category Pill Strip

private final class TextEmojiCategoryStrip: UIView, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
    var languageID: String = "en" {
        didSet {
            guard languageID != oldValue else { return }
            collectionView.reloadData()
        }
    }

    var categories: [TextEmojiCategory] = [] {
        didSet {
            guard categories != oldValue else { return }
            collectionView.reloadData()
        }
    }

    var selectedCategory: TextEmojiCategory = .recents {
        didSet {
            guard selectedCategory != oldValue else { return }
            updateSelection(scrollIntoView: true)
        }
    }

    var onSelectCategory: ((TextEmojiCategory) -> Void)?

    private let collectionView: UICollectionView

    override init(frame: CGRect) {
        let flow = UICollectionViewFlowLayout()
        flow.scrollDirection = .horizontal
        flow.minimumLineSpacing = 4
        flow.minimumInteritemSpacing = 4
        flow.sectionInset = UIEdgeInsets(top: 0, left: 10, bottom: 0, right: 10)
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: flow)
        super.init(frame: frame)
        backgroundColor = .hitTestClear

        collectionView.backgroundColor = .clear
        collectionView.showsHorizontalScrollIndicator = false
        collectionView.alwaysBounceHorizontal = true
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.register(CategoryPillCell.self, forCellWithReuseIdentifier: CategoryPillCell.reuseIdentifier)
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

    private func updateSelection(scrollIntoView: Bool) {
        for cell in collectionView.visibleCells {
            if let pillCell = cell as? CategoryPillCell,
               let indexPath = collectionView.indexPath(for: cell),
               categories.indices.contains(indexPath.item) {
                pillCell.setActive(categories[indexPath.item] == selectedCategory)
            }
        }
        if scrollIntoView,
           let index = categories.firstIndex(of: selectedCategory),
           collectionView.numberOfItems(inSection: 0) > index {
            collectionView.scrollToItem(
                at: IndexPath(item: index, section: 0),
                at: .centeredHorizontally,
                animated: true
            )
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
            withReuseIdentifier: CategoryPillCell.reuseIdentifier,
            for: indexPath
        )
        if let cell = cell as? CategoryPillCell, categories.indices.contains(indexPath.item) {
            let category = categories[indexPath.item]
            cell.configure(
                title: category.tabLabel(forLanguage: languageID),
                isRecents: category == .recents,
                isActive: category == selectedCategory
            )
            cell.accessibilityLabel = category.accessibilityTitle(forLanguage: languageID)
        }
        return cell
    }

    func collectionView(
        _ collectionView: UICollectionView,
        layout collectionViewLayout: UICollectionViewLayout,
        sizeForItemAt indexPath: IndexPath
    ) -> CGSize {
        guard categories.indices.contains(indexPath.item) else { return .zero }
        let category = categories[indexPath.item]
        let title = category.tabLabel(forLanguage: languageID)
        let font = UIFont.systemFont(ofSize: category == .recents ? 11 : 13, weight: category == .recents ? .semibold : .medium)
        let width = ceil((title as NSString).size(withAttributes: [.font: font]).width) + 22
        return CGSize(width: max(54, width), height: max(24, bounds.height - 4))
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard categories.indices.contains(indexPath.item) else { return }
        let category = categories[indexPath.item]
        selectedCategory = category
        onSelectCategory?(category)
    }
}

private final class CategoryPillCell: UICollectionViewCell {
    static let reuseIdentifier = "textEmojiCategoryPill"

    private let pillView = UIView()
    private let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        pillView.layer.cornerCurve = .continuous
        contentView.addSubview(pillView)

        label.textAlignment = .center
        contentView.addSubview(label)

        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(title: String, isRecents: Bool, isActive: Bool) {
        label.font = .systemFont(ofSize: isRecents ? 11 : 13, weight: isRecents ? .semibold : .medium)
        label.text = title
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
