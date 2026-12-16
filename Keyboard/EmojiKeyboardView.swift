import KeyboardCore
import UIKit

final class EmojiKeyboardView: UIView, UICollectionViewDataSource, UICollectionViewDelegate {
    enum Mode: Int, CaseIterable {
        case emoji
        case stickers
        case textEmojis
    }

    var mode: Mode = .emoji {
        didSet {
            guard mode != oldValue else { return }
            updateVisibleMode()
        }
    }

    var languageID: String = "en" {
        didSet {
            guard languageID != oldValue else { return }
            updateLocalizedChrome()
            collectionView.reloadData()
            textEmojiView.languageID = languageID
            stickerView.languageID = languageID
        }
    }

    var isCompactHeight = false {
        didSet {
            guard isCompactHeight != oldValue else { return }
            gridLayout.rowCount = isCompactHeight ? 3 : 4
            gridLayout.invalidateLayout()
            textEmojiView.isCompactHeight = isCompactHeight
            stickerView.isCompactHeight = isCompactHeight
            setNeedsLayout()
        }
    }

    var recentEmojis: [String] = [] {
        didSet {
            guard recentEmojis != oldValue else { return }
            rebuildSections(preservingScrollPosition: true)
        }
    }

    var recentTextEmojis: [String] = [] {
        didSet {
            guard recentTextEmojis != oldValue else { return }
            textEmojiView.recentItems = recentTextEmojis
        }
    }

    var onSelectEmoji: ((String) -> Void)?
    var onSelectTextEmoji: ((String) -> Void)?
    var onSelectSticker: ((StickerItem) -> Void)?
    var onOpenSearch: (() -> Void)?
    var onDismiss: (() -> Void)?
    var onBackspace: (() -> Void)?

    private let catalog: EmojiCatalog
    private var sections: [EmojiCatalog.Section] = []

    // Emoji tab subviews
    private let emojiPageContainer = UIView()
    private let searchButton = EmojiSearchPillButton()
    private let gridLayout = HorizontalEmojiGridLayout()
    private let collectionView: UICollectionView
    private let categoryBar = EmojiCategoryBar()

    // Stickers & Text Emojis tabs
    private let stickerView: StickerGridView
    private let textEmojiView = TextEmojiGridView()

    // Shared bottom mode switcher bar: ABC | Emoji | Stickers | :-) | Backspace
    private let bottomBar = UIView()
    private let returnButton = EmojiToolbarButton()
    private let modeSwitcher = EmojiPanelModeSwitcher()
    private let backspaceButton = EmojiBackspaceButton()

    private var isProgrammaticScroll = false
    private var lastBoundsSize: CGSize = .zero

    init(
        catalog: EmojiCatalog = .shared,
        stickerStore: StickerStore = .shared(),
        stickerRenderer: StickerRenderer? = nil
    ) {
        self.catalog = catalog
        self.collectionView = UICollectionView(frame: .zero, collectionViewLayout: gridLayout)
        self.stickerView = StickerGridView(store: stickerStore, renderer: stickerRenderer ?? .shared)
        super.init(frame: .zero)
        backgroundColor = .hitTestClear

        // Emoji page
        emojiPageContainer.backgroundColor = .clear
        addSubview(emojiPageContainer)

        searchButton.addAction(UIAction { [weak self] _ in
            self?.onOpenSearch?()
        }, for: .touchUpInside)
        emojiPageContainer.addSubview(searchButton)

        collectionView.backgroundColor = .clear
        collectionView.showsHorizontalScrollIndicator = false
        collectionView.showsVerticalScrollIndicator = false
        collectionView.alwaysBounceHorizontal = true
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.register(EmojiGridCell.self, forCellWithReuseIdentifier: EmojiGridCell.reuseIdentifier)
        collectionView.register(
            EmojiSectionHeaderView.self,
            forSupplementaryViewOfKind: HorizontalEmojiGridLayout.headerElementKind,
            withReuseIdentifier: EmojiSectionHeaderView.reuseIdentifier
        )
        if #available(iOS 26.0, *) {
            collectionView.topEdgeEffect.isHidden = true
            collectionView.bottomEdgeEffect.isHidden = true
            collectionView.leftEdgeEffect.isHidden = true
            collectionView.rightEdgeEffect.isHidden = true
        }
        emojiPageContainer.addSubview(collectionView)

        categoryBar.onSelectCategory = { [weak self] category in
            self?.scrollToCategory(category, animated: false)
        }
        emojiPageContainer.addSubview(categoryBar)

        // Stickers page
        stickerView.isHidden = true
        stickerView.onSelectSticker = { [weak self] item in
            self?.onSelectSticker?(item)
        }
        addSubview(stickerView)

        // Text Emojis page
        textEmojiView.isHidden = true
        textEmojiView.onSelectTextEmoji = { [weak self] kaomoji in
            self?.onSelectTextEmoji?(kaomoji)
        }
        addSubview(textEmojiView)

        // Shared bottom navigation bar
        bottomBar.backgroundColor = .hitTestClear
        addSubview(bottomBar)

        returnButton.addAction(UIAction { [weak self] _ in
            self?.onDismiss?()
        }, for: .touchUpInside)
        bottomBar.addSubview(returnButton)

        modeSwitcher.onSelectMode = { [weak self] newMode in
            self?.mode = newMode
        }
        bottomBar.addSubview(modeSwitcher)

        backspaceButton.onTrigger = { [weak self] in
            self?.onBackspace?()
        }
        bottomBar.addSubview(backspaceButton)

        rebuildSections(preservingScrollPosition: false)
        updateLocalizedChrome()
        updateVisibleMode()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func resetToStart() {
        rebuildSections(preservingScrollPosition: false)
        if !sections.isEmpty {
            collectionView.setContentOffset(.zero, animated: false)
            categoryBar.selectedCategory = sections[0].category
        }
        textEmojiView.resetToStart()
        stickerView.reloadStickers()
    }

    func reloadStickers() {
        stickerView.reloadStickers()
    }

    func showStickerToast(_ message: String) {
        stickerView.showToast(message)
    }

    override var isHidden: Bool {
        didSet {
            if isHidden {
                stopRepeatingActions()
            }
        }
    }

    func stopRepeatingActions() {
        backspaceButton.cancelRepeat()
    }

    private func updateVisibleMode() {
        emojiPageContainer.isHidden = mode != .emoji
        stickerView.isHidden = mode != .stickers
        textEmojiView.isHidden = mode != .textEmojis
        modeSwitcher.selectedMode = mode
        if mode == .stickers {
            stickerView.reloadStickers()
        }
        setNeedsLayout()
    }

    private func rebuildSections(preservingScrollPosition: Bool) {
        let effectiveRecents = recentEmojis.isEmpty ? EmojiCatalog.defaultPopularEmojis : recentEmojis
        var built: [EmojiCatalog.Section] = []
        if !effectiveRecents.isEmpty {
            built.append(EmojiCatalog.Section(category: .recents, emojis: effectiveRecents))
        }
        built.append(contentsOf: catalog.sections)
        sections = built
        categoryBar.categories = sections.map(\.category)

        let savedOffset = collectionView.contentOffset
        collectionView.reloadData()
        if preservingScrollPosition {
            collectionView.layoutIfNeeded()
            let maxX = max(0, collectionView.contentSize.width - collectionView.bounds.width)
            collectionView.contentOffset = CGPoint(x: min(savedOffset.x, maxX), y: 0)
        } else if let first = sections.first?.category {
            categoryBar.selectedCategory = first
        }
    }

    private func updateLocalizedChrome() {
        let isChinese = languageID.hasPrefix("zh")
        searchButton.placeholder = isChinese ? "搜索表情" : "Search Emoji"
        returnButton.titleText = isChinese ? "拼音" : "ABC"
        returnButton.accessibilityLabel = isChinese ? "返回拼音键盘" : "Return to letters"
        backspaceButton.accessibilityLabel = isChinese ? "删除" : "Delete"
        modeSwitcher.languageID = languageID
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let horizontalInset: CGFloat = 8
        let bottomHeight: CGFloat = isCompactHeight ? 34 : 40
        let bottomPadding: CGFloat = isCompactHeight ? 2 : 3

        let bottomY = max(0, bounds.height - bottomHeight - bottomPadding)
        bottomBar.frame = CGRect(x: 0, y: bottomY, width: bounds.width, height: bottomHeight)

        let sideButtonWidth: CGFloat = 48
        returnButton.frame = CGRect(x: horizontalInset, y: 2, width: sideButtonWidth, height: bottomHeight - 4)
        backspaceButton.frame = CGRect(
            x: bounds.width - horizontalInset - sideButtonWidth,
            y: 2,
            width: sideButtonWidth,
            height: bottomHeight - 4
        )
        let switcherLeft = returnButton.frame.maxX + 8
        let switcherWidth = max(0, backspaceButton.frame.minX - 8 - switcherLeft)
        modeSwitcher.frame = CGRect(x: switcherLeft, y: 0, width: switcherWidth, height: bottomHeight)

        let pageFrame = CGRect(x: 0, y: 0, width: bounds.width, height: bottomY)
        emojiPageContainer.frame = pageFrame
        stickerView.frame = pageFrame
        textEmojiView.frame = pageFrame

        // Layout inside emojiPageContainer
        let topPadding: CGFloat = isCompactHeight ? 3 : 5
        let searchHeight: CGFloat = isCompactHeight ? 30 : 34
        let categoryBarHeight: CGFloat = isCompactHeight ? 24 : 28

        searchButton.frame = CGRect(
            x: horizontalInset,
            y: topPadding,
            width: max(0, pageFrame.width - horizontalInset * 2),
            height: searchHeight
        )
        let catY = max(searchButton.frame.maxY, pageFrame.height - categoryBarHeight - 2)
        categoryBar.frame = CGRect(
            x: horizontalInset,
            y: catY,
            width: max(0, pageFrame.width - horizontalInset * 2),
            height: categoryBarHeight
        )
        let gridTop = searchButton.frame.maxY + (isCompactHeight ? 2 : 4)
        let gridHeight = max(0, catY - gridTop)
        collectionView.frame = CGRect(x: 0, y: gridTop, width: pageFrame.width, height: gridHeight)

        if bounds.size != lastBoundsSize {
            lastBoundsSize = bounds.size
            gridLayout.invalidateLayout()
        }
    }

    private func scrollToCategory(_ category: EmojiCategory, animated: Bool) {
        guard let sectionIndex = sections.firstIndex(where: { $0.category == category }) else { return }
        collectionView.layoutIfNeeded()
        let targetX = gridLayout.originX(forSection: sectionIndex)
        let maxX = max(0, collectionView.contentSize.width - collectionView.bounds.width)
        let clampedX = min(max(0, targetX), maxX)
        isProgrammaticScroll = true
        collectionView.setContentOffset(CGPoint(x: clampedX, y: 0), animated: animated)
        categoryBar.selectedCategory = category
        if !animated {
            isProgrammaticScroll = false
        }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard !isProgrammaticScroll else { return }
        if let section = gridLayout.sectionIndex(atOffsetX: scrollView.contentOffset.x + 24),
           sections.indices.contains(section) {
            categoryBar.selectedCategory = sections[section].category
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
        sections[section].emojis.count
    }

    func collectionView(
        _ collectionView: UICollectionView,
        cellForItemAt indexPath: IndexPath
    ) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(
            withReuseIdentifier: EmojiGridCell.reuseIdentifier,
            for: indexPath
        )
        if let cell = cell as? EmojiGridCell,
           sections.indices.contains(indexPath.section),
           sections[indexPath.section].emojis.indices.contains(indexPath.item) {
            cell.configure(emoji: sections[indexPath.section].emojis[indexPath.item], fontSize: gridLayout.emojiFontSize)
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
            withReuseIdentifier: EmojiSectionHeaderView.reuseIdentifier,
            for: indexPath
        )
        if let header = header as? EmojiSectionHeaderView, sections.indices.contains(indexPath.section) {
            header.title = sections[indexPath.section].category.title(forLanguage: languageID).uppercased()
        }
        return header
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard sections.indices.contains(indexPath.section),
              sections[indexPath.section].emojis.indices.contains(indexPath.item) else { return }
        let emoji = sections[indexPath.section].emojis[indexPath.item]
        onSelectEmoji?(emoji)
    }
}

// MARK: - Bottom 3-Mode Switcher (Emoji | Stickers | :-) )

private final class EmojiPanelModeSwitcher: UIView {
    var selectedMode: EmojiKeyboardView.Mode = .emoji {
        didSet {
            guard selectedMode != oldValue else { return }
            updateAppearance()
        }
    }

    var languageID: String = "en" {
        didSet {
            updateAccessibilityLabels()
        }
    }

    var onSelectMode: ((EmojiKeyboardView.Mode) -> Void)?

    private let emojiButton = ModeTabButton(kind: .symbol("face.smiling"))
    private let stickersButton = ModeTabButton(kind: .stickerIcon)
    private let textEmojisButton = ModeTabButton(kind: .text(":-)"))
    private let activeUnderline = UIView()

    private var buttons: [ModeTabButton] { [emojiButton, stickersButton, textEmojisButton] }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .hitTestClear

        activeUnderline.backgroundColor = .systemBlue
        activeUnderline.layer.cornerRadius = 1.25
        activeUnderline.isUserInteractionEnabled = false
        addSubview(activeUnderline)

        for (index, button) in buttons.enumerated() {
            let mode = EmojiKeyboardView.Mode.allCases[index]
            button.addAction(UIAction { [weak self] _ in
                guard let self else { return }
                self.selectedMode = mode
                self.onSelectMode?(mode)
            }, for: .touchUpInside)
            addSubview(button)
        }
        updateAccessibilityLabels()
        updateAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func updateAccessibilityLabels() {
        let isChinese = languageID.hasPrefix("zh")
        emojiButton.accessibilityLabel = isChinese ? "表情" : "Emoji"
        stickersButton.accessibilityLabel = isChinese ? "贴纸" : "Stickers"
        textEmojisButton.accessibilityLabel = isChinese ? "颜文字" : "Text Emojis"
    }

    private func updateAppearance() {
        for (index, button) in buttons.enumerated() {
            button.isActiveTab = index == selectedMode.rawValue
        }
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let count = buttons.count
        guard count > 0 else { return }
        let slotWidth = min(66, bounds.width / CGFloat(count))
        let totalWidth = slotWidth * CGFloat(count)
        let startX = (bounds.width - totalWidth) / 2

        for (index, button) in buttons.enumerated() {
            let frame = CGRect(x: startX + CGFloat(index) * slotWidth, y: 0, width: slotWidth, height: bounds.height)
            button.frame = frame
            if index == selectedMode.rawValue {
                let barWidth = min(38, slotWidth - 14)
                activeUnderline.frame = CGRect(
                    x: frame.midX - barWidth / 2,
                    y: max(0, bounds.height - 3.5),
                    width: barWidth,
                    height: 2.5
                )
            }
        }
    }
}

private final class ModeTabButton: UIControl {
    enum Kind {
        case symbol(String)
        case stickerIcon
        case text(String)
    }

    var isActiveTab = false {
        didSet {
            updateColors()
        }
    }

    private let kind: Kind
    private let imageView = UIImageView()
    private let label = UILabel()
    private let stickerIconView = StickerTabIconView()

    init(kind: Kind) {
        self.kind = kind
        super.init(frame: .zero)
        isAccessibilityElement = true
        accessibilityTraits = .button

        switch kind {
        case .symbol(let name):
            imageView.image = UIImage(
                systemName: name,
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .regular)
            )
            imageView.contentMode = .center
            imageView.isUserInteractionEnabled = false
            addSubview(imageView)
        case .stickerIcon:
            stickerIconView.isUserInteractionEnabled = false
            addSubview(stickerIconView)
        case .text(let title):
            label.text = title
            label.font = .systemFont(ofSize: 16, weight: .semibold)
            label.textAlignment = .center
            label.isUserInteractionEnabled = false
            addSubview(label)
        }
        updateColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isHighlighted: Bool {
        didSet {
            alpha = isHighlighted ? 0.55 : 1.0
        }
    }

    private func updateColors() {
        let color: UIColor = isActiveTab ? .systemBlue : .label
        imageView.tintColor = color
        label.textColor = color
        stickerIconView.tintColor = color
        if isActiveTab {
            accessibilityTraits.insert(.selected)
        } else {
            accessibilityTraits.remove(.selected)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let contentFrame = bounds.inset(by: UIEdgeInsets(top: 0, left: 0, bottom: 3, right: 0))
        imageView.frame = contentFrame
        label.frame = contentFrame
        let iconSize: CGFloat = 20
        stickerIconView.frame = CGRect(
            x: contentFrame.midX - iconSize / 2,
            y: contentFrame.midY - iconSize / 2,
            width: iconSize,
            height: iconSize
        )
    }
}

/// Crisp peeled-corner smiley sticker vector icon matching the iOS/Gboard sticker tab icon.
private final class StickerTabIconView: UIView {
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        contentMode = .redraw
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func tintColorDidChange() {
        super.tintColorDidChange()
        setNeedsDisplay()
    }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        let color = tintColor ?? .label
        ctx.setStrokeColor(color.cgColor)
        ctx.setFillColor(color.cgColor)
        ctx.setLineWidth(1.65)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        let b = rect.insetBy(dx: 1.5, dy: 1.5)
        let r: CGFloat = 4.2
        let peel: CGFloat = 5.5

        // Rounded square with bottom-right corner peeled up.
        let outline = UIBezierPath()
        outline.move(to: CGPoint(x: b.minX + r, y: b.minY))
        outline.addLine(to: CGPoint(x: b.maxX - r, y: b.minY))
        outline.addArc(
            withCenter: CGPoint(x: b.maxX - r, y: b.minY + r),
            radius: r,
            startAngle: -.pi / 2,
            endAngle: 0,
            clockwise: true
        )
        outline.addLine(to: CGPoint(x: b.maxX, y: b.maxY - peel))
        outline.addLine(to: CGPoint(x: b.maxX - peel, y: b.maxY))
        outline.addLine(to: CGPoint(x: b.minX + r, y: b.maxY))
        outline.addArc(
            withCenter: CGPoint(x: b.minX + r, y: b.maxY - r),
            radius: r,
            startAngle: .pi / 2,
            endAngle: .pi,
            clockwise: true
        )
        outline.addLine(to: CGPoint(x: b.minX, y: b.minY + r))
        outline.addArc(
            withCenter: CGPoint(x: b.minX + r, y: b.minY + r),
            radius: r,
            startAngle: .pi,
            endAngle: -.pi / 2,
            clockwise: true
        )
        outline.close()
        outline.stroke()

        // Folded corner flap.
        let flap = UIBezierPath()
        flap.move(to: CGPoint(x: b.maxX - peel, y: b.maxY))
        flap.addLine(to: CGPoint(x: b.maxX - peel, y: b.maxY - peel + 1))
        flap.addQuadCurve(
            to: CGPoint(x: b.maxX - peel + 1, y: b.maxY - peel),
            controlPoint: CGPoint(x: b.maxX - peel, y: b.maxY - peel)
        )
        flap.addLine(to: CGPoint(x: b.maxX, y: b.maxY - peel))
        flap.stroke()

        // Eyes & smile inside the sticker.
        let eyeR: CGFloat = 1.2
        ctx.fillEllipse(in: CGRect(x: b.minX + b.width * 0.28 - eyeR, y: b.minY + b.height * 0.36 - eyeR, width: eyeR * 2, height: eyeR * 2))
        ctx.fillEllipse(in: CGRect(x: b.minX + b.width * 0.64 - eyeR, y: b.minY + b.height * 0.36 - eyeR, width: eyeR * 2, height: eyeR * 2))

        let smile = UIBezierPath()
        smile.move(to: CGPoint(x: b.minX + b.width * 0.28, y: b.minY + b.height * 0.56))
        smile.addQuadCurve(
            to: CGPoint(x: b.minX + b.width * 0.64, y: b.minY + b.height * 0.56),
            controlPoint: CGPoint(x: b.minX + b.width * 0.46, y: b.minY + b.height * 0.72)
        )
        smile.stroke()
    }
}

// MARK: - Horizontal Multi-Row Emoji Layout

private final class HorizontalEmojiGridLayout: UICollectionViewLayout {
    static let headerElementKind = "emojiSectionHeader"

    var rowCount: Int = 4
    private(set) var emojiFontSize: CGFloat = 28

    private struct SectionMetrics {
        let itemCount: Int
        let columnCount: Int
        let minX: CGFloat
        let width: CGFloat
    }

    private let horizontalEdgeInset: CGFloat = 10
    private let sectionSpacing: CGFloat = 14
    private let headerHeight: CGFloat = 18

    private var sectionMetrics: [SectionMetrics] = []
    private var cellWidth: CGFloat = 42
    private var cellHeight: CGFloat = 34
    private var contentWidth: CGFloat = 0

    override func prepare() {
        super.prepare()
        guard let collectionView else { return }
        let height = collectionView.bounds.height
        let rows = max(1, rowCount)
        let gridHeight = max(1, height - headerHeight)
        cellHeight = floor(gridHeight / CGFloat(rows))
        cellWidth = max(38, min(46, cellHeight + 5))
        emojiFontSize = min(30, max(22, floor(cellHeight * 0.76)))

        let sectionCount = collectionView.numberOfSections
        var metrics: [SectionMetrics] = []
        metrics.reserveCapacity(sectionCount)

        var x = horizontalEdgeInset
        for section in 0..<sectionCount {
            let count = collectionView.numberOfItems(inSection: section)
            let cols = count > 0 ? (count + rows - 1) / rows : 0
            let width = max(cols > 0 ? CGFloat(cols) * cellWidth : 0, count > 0 ? 120 : 0)
            metrics.append(SectionMetrics(itemCount: count, columnCount: cols, minX: x, width: width))
            if count > 0 {
                x += width + sectionSpacing
            }
        }
        sectionMetrics = metrics
        contentWidth = max(collectionView.bounds.width, x - sectionSpacing + horizontalEdgeInset)
    }

    override var collectionViewContentSize: CGSize {
        guard let collectionView else { return .zero }
        return CGSize(width: contentWidth, height: collectionView.bounds.height)
    }

    func originX(forSection section: Int) -> CGFloat {
        guard sectionMetrics.indices.contains(section) else { return 0 }
        return max(0, sectionMetrics[section].minX - horizontalEdgeInset)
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
            let sectionMaxX = metric.minX + metric.width
            if sectionMaxX < rect.minX || metric.minX > rect.maxX {
                continue
            }

            if let headerAttr = layoutAttributesForSupplementaryView(
                ofKind: Self.headerElementKind,
                at: IndexPath(item: 0, section: section)
            ) {
                attributes.append(headerAttr)
            }

            let firstCol = max(0, Int(floor((rect.minX - metric.minX) / cellWidth)))
            let lastCol = min(metric.columnCount - 1, Int(ceil((rect.maxX - metric.minX) / cellWidth)))
            guard firstCol <= lastCol else { continue }

            for col in firstCol...lastCol {
                let startItem = col * rows
                let endItem = min(metric.itemCount, startItem + rows)
                for item in startItem..<endItem {
                    let indexPath = IndexPath(item: item, section: section)
                    if let attr = layoutAttributesForItem(at: indexPath) {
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
            x: metric.minX + CGFloat(col) * cellWidth,
            y: headerHeight + CGFloat(row) * cellHeight,
            width: cellWidth,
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
            min(collectionView.contentOffset.x + horizontalEdgeInset, metric.minX + metric.width - headerWidth)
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

// MARK: - Subviews & Cells

final class EmojiGridCell: UICollectionViewCell {
    static let reuseIdentifier = "emojiCell"

    private let highlightPill = UIView()
    private let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        highlightPill.layer.cornerRadius = 9
        highlightPill.layer.cornerCurve = .continuous
        highlightPill.backgroundColor = .clear
        contentView.addSubview(highlightPill)

        label.textAlignment = .center
        contentView.addSubview(label)

        isAccessibilityElement = true
        accessibilityTraits = .keyboardKey
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(emoji: String, fontSize: CGFloat) {
        label.font = .systemFont(ofSize: fontSize)
        label.text = emoji
        accessibilityLabel = emoji
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        highlightPill.frame = contentView.bounds.insetBy(dx: 2, dy: 2)
        label.frame = contentView.bounds
    }

    override var isHighlighted: Bool {
        didSet {
            highlightPill.backgroundColor = isHighlighted ? .emojiSelectionPill : .clear
        }
    }
}

private final class EmojiSectionHeaderView: UICollectionReusableView {
    static let reuseIdentifier = "emojiSectionHeader"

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

private final class EmojiSearchPillButton: UIControl {
    var placeholder: String = "Search Emoji" {
        didSet {
            placeholderLabel.text = placeholder
            accessibilityLabel = placeholder
        }
    }

    private let iconView = UIImageView()
    private let placeholderLabel = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .emojiSearchBarFill
        layer.cornerCurve = .continuous
        isAccessibilityElement = true
        accessibilityTraits = .searchField

        iconView.image = UIImage(
            systemName: "magnifyingglass",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .medium)
        )
        iconView.tintColor = .secondaryLabel
        iconView.contentMode = .center
        iconView.isUserInteractionEnabled = false
        addSubview(iconView)

        placeholderLabel.font = .systemFont(ofSize: 15, weight: .regular)
        placeholderLabel.textColor = .secondaryLabel
        placeholderLabel.text = placeholder
        placeholderLabel.isUserInteractionEnabled = false
        addSubview(placeholderLabel)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isHighlighted: Bool {
        didSet {
            alpha = isHighlighted ? 0.72 : 1.0
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.height / 2
        let iconWidth: CGFloat = 24
        let leading: CGFloat = 10
        iconView.frame = CGRect(x: leading, y: 0, width: iconWidth, height: bounds.height)
        let textX = iconView.frame.maxX + 4
        placeholderLabel.frame = CGRect(x: textX, y: 0, width: max(0, bounds.width - textX - 12), height: bounds.height)
    }
}

private final class EmojiToolbarButton: UIControl {
    var titleText: String = "ABC" {
        didSet {
            label.text = titleText
        }
    }

    private let pillView = UIView()
    private let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isAccessibilityElement = true
        accessibilityTraits = .button

        pillView.layer.cornerCurve = .continuous
        pillView.backgroundColor = .emojiSearchBarFill
        pillView.isUserInteractionEnabled = false
        addSubview(pillView)

        label.font = .systemFont(ofSize: 14, weight: .medium)
        label.textColor = .label
        label.textAlignment = .center
        label.text = titleText
        label.isUserInteractionEnabled = false
        addSubview(label)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isHighlighted: Bool {
        didSet {
            pillView.backgroundColor = isHighlighted ? .emojiSelectionPill : .emojiSearchBarFill
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let pillHeight = min(32, bounds.height)
        pillView.frame = CGRect(x: 0, y: (bounds.height - pillHeight) / 2, width: bounds.width, height: pillHeight)
        pillView.layer.cornerRadius = pillHeight / 2
        label.frame = pillView.frame
    }
}

private final class EmojiBackspaceButton: UIView {
    var onTrigger: (() -> Void)?

    private static let repeatDelay: TimeInterval = 0.5
    private static let repeatInterval: TimeInterval = 0.1

    private let pillView = UIView()
    private let imageView = UIImageView()
    private weak var activeTouch: UITouch?
    private lazy var repeatController = KeyRepeatController<ObjectIdentifier> { onTick in
        let timer = Timer(
            fire: Date(timeIntervalSinceNow: Self.repeatDelay),
            interval: Self.repeatInterval,
            repeats: true
        ) { timer in
            let shouldContinue = MainActor.assumeIsolated {
                onTick()
            }
            if !shouldContinue {
                timer.invalidate()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        return {
            timer.invalidate()
        }
    }
    private var isPressed = false {
        didSet {
            guard isPressed != oldValue else { return }
            updateAppearance()
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .hitTestClear
        isAccessibilityElement = true
        accessibilityTraits = .keyboardKey

        pillView.layer.cornerCurve = .continuous
        pillView.isUserInteractionEnabled = false
        addSubview(pillView)

        imageView.contentMode = .center
        imageView.tintColor = .label
        imageView.isUserInteractionEnabled = false
        addSubview(imageView)

        updateAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func willMove(toWindow newWindow: UIWindow?) {
        super.willMove(toWindow: newWindow)
        if newWindow == nil {
            cancelRepeat()
        }
    }

    func cancelRepeat() {
        repeatController.cancel()
        activeTouch = nil
        isPressed = false
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let pillHeight = min(32, bounds.height)
        pillView.frame = CGRect(x: 0, y: (bounds.height - pillHeight) / 2, width: bounds.width, height: pillHeight)
        pillView.layer.cornerRadius = pillHeight / 2
        imageView.frame = pillView.frame
    }

    private func updateAppearance() {
        pillView.backgroundColor = isPressed ? .emojiSelectionPill : .emojiSearchBarFill
        let name = isPressed ? "delete.left.fill" : "delete.left"
        imageView.image = UIImage(
            systemName: name,
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .regular)
        )
    }

    override func accessibilityActivate() -> Bool {
        onTrigger?()
        return true
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first else { return }
        isPressed = true
        activeTouch = touch
        repeatController.begin(
            for: ObjectIdentifier(touch),
            canContinue: { [weak self, weak touch] in
                guard let self,
                      let touch,
                      self.isPressed,
                      self.isVisibleInWindow,
                      self.isUserInteractionEnabled,
                      self.activeTouch === touch,
                      Self.isActiveTouchPhase(touch.phase)
                else { return false }
                return true
            },
            onStale: { [weak self] _ in
                self?.cancelRepeat()
            },
            onTrigger: { [weak self] in
                self?.onTrigger?()
            }
        )
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let activeTouch, touches.contains(activeTouch) else { return }
        if !bounds.insetBy(dx: -24, dy: -24).contains(activeTouch.location(in: self)) {
            cancelRepeat()
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        if activeTouch == nil || touches.contains(where: { $0 === activeTouch }) {
            cancelRepeat()
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        if activeTouch == nil || touches.contains(where: { $0 === activeTouch }) {
            cancelRepeat()
        }
    }

    private var isVisibleInWindow: Bool {
        window != nil && sequence(first: self as UIView, next: \.superview).allSatisfy { !$0.isHidden }
    }

    private static func isActiveTouchPhase(_ phase: UITouch.Phase) -> Bool {
        switch phase {
        case .began, .moved, .stationary:
            true
        default:
            false
        }
    }
}

private final class EmojiCategoryBar: UIView {
    var categories: [EmojiCategory] = [] {
        didSet {
            guard categories != oldValue else { return }
            rebuildIcons()
        }
    }

    var selectedCategory: EmojiCategory = .recents {
        didSet {
            guard selectedCategory != oldValue else { return }
            updateSelection()
        }
    }

    var onSelectCategory: ((EmojiCategory) -> Void)?

    private let selectionPill = UIView()
    private var iconViews: [UIImageView] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .hitTestClear
        selectionPill.backgroundColor = .emojiSelectionPill
        selectionPill.layer.cornerCurve = .continuous
        selectionPill.isUserInteractionEnabled = false
        addSubview(selectionPill)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func rebuildIcons() {
        iconViews.forEach { $0.removeFromSuperview() }
        let config = UIImage.SymbolConfiguration(pointSize: 13, weight: .medium)
        iconViews = categories.map { category in
            let imageView = UIImageView(image: UIImage(systemName: category.symbolName, withConfiguration: config))
            imageView.contentMode = .center
            imageView.isUserInteractionEnabled = false
            addSubview(imageView)
            return imageView
        }
        updateSelection()
        setNeedsLayout()
    }

    private func updateSelection() {
        for (index, category) in categories.enumerated() where iconViews.indices.contains(index) {
            iconViews[index].tintColor = category == selectedCategory ? .label : .secondaryLabel
        }
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard !iconViews.isEmpty else {
            selectionPill.isHidden = true
            return
        }
        let itemWidth = bounds.width / CGFloat(iconViews.count)
        let pillDiameter = min(24, min(itemWidth - 2, bounds.height - 2))
        selectionPill.isHidden = true

        for (index, iconView) in iconViews.enumerated() {
            let cellFrame = CGRect(x: CGFloat(index) * itemWidth, y: 0, width: itemWidth, height: bounds.height)
            iconView.frame = cellFrame
            if categories.indices.contains(index), categories[index] == selectedCategory {
                selectionPill.isHidden = false
                selectionPill.frame = CGRect(
                    x: cellFrame.midX - pillDiameter / 2,
                    y: cellFrame.midY - pillDiameter / 2,
                    width: pillDiameter,
                    height: pillDiameter
                )
                selectionPill.layer.cornerRadius = pillDiameter / 2
            }
        }
    }

    private func select(at point: CGPoint) {
        guard !categories.isEmpty, bounds.width > 0 else { return }
        let rawIndex = Int(floor((point.x / bounds.width) * CGFloat(categories.count)))
        let index = min(max(0, rawIndex), categories.count - 1)
        let category = categories[index]
        if category != selectedCategory {
            selectedCategory = category
            onSelectCategory?(category)
        }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first else { return }
        select(at: touch.location(in: self))
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first else { return }
        select(at: touch.location(in: self))
    }
}
