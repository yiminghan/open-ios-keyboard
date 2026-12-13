import KeyboardCore
import UIKit

final class EmojiSearchBarView: UIView, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
    struct Model: Equatable {
        var languageID: String = "en"
        var query: String = ""
        var markedText: String = ""
        var emojis: [String] = []
        var candidates: [Candidate] = []
        var showsCandidateStrip: Bool = false
    }

    var model = Model() {
        didSet {
            guard model != oldValue else { return }
            applyModel(previous: oldValue)
        }
    }

    var isCompactHeight = false {
        didSet {
            guard isCompactHeight != oldValue else { return }
            setNeedsLayout()
        }
    }

    var onBack: (() -> Void)?
    var onDone: (() -> Void)?
    var onClear: (() -> Void)?
    var onSelectEmoji: ((String) -> Void)?
    var onSelectCandidate: ((Candidate) -> Void)?

    func preferredHeight(forCompactHeight compact: Bool, showsCandidateStrip: Bool) -> CGFloat {
        let topPad: CGFloat = compact ? 3 : 5
        let searchRow: CGFloat = compact ? 32 : 36
        let gap: CGFloat = compact ? 2 : 4
        let emojiRow: CGFloat = compact ? 38 : 44
        let candidateRow: CGFloat = showsCandidateStrip ? (compact ? 30 : 34) : 0
        return topPad + searchRow + gap + emojiRow + candidateRow
    }

    private let backButton = UIButton(type: .system)
    private let doneButton = UIButton(type: .system)
    private let fieldPill = UIView()
    private let searchIcon = UIImageView()
    private let queryLabel = UILabel()
    private let caretView = UIView()
    private let clearButton = UIButton(type: .system)
    private let emojiCollectionView: UICollectionView
    private let emptyLabel = UILabel()
    private let candidateBar = CandidateBarView()
    private let dividerView = UIView()

    override init(frame: CGRect) {
        let flow = UICollectionViewFlowLayout()
        flow.scrollDirection = .horizontal
        flow.minimumLineSpacing = 2
        flow.minimumInteritemSpacing = 2
        flow.sectionInset = UIEdgeInsets(top: 0, left: 8, bottom: 0, right: 8)
        emojiCollectionView = UICollectionView(frame: .zero, collectionViewLayout: flow)
        super.init(frame: frame)
        backgroundColor = .hitTestClear

        let backConfig = UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold)
        backButton.setImage(UIImage(systemName: "chevron.left", withConfiguration: backConfig), for: .normal)
        backButton.tintColor = .label
        backButton.addAction(UIAction { [weak self] _ in self?.onBack?() }, for: .touchUpInside)
        addSubview(backButton)

        doneButton.titleLabel?.font = .systemFont(ofSize: 15, weight: .medium)
        doneButton.setTitleColor(.systemBlue, for: .normal)
        doneButton.addAction(UIAction { [weak self] _ in self?.onDone?() }, for: .touchUpInside)
        addSubview(doneButton)

        fieldPill.backgroundColor = .emojiSearchBarFill
        fieldPill.layer.cornerCurve = .continuous
        addSubview(fieldPill)

        searchIcon.image = UIImage(
            systemName: "magnifyingglass",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .medium)
        )
        searchIcon.tintColor = .secondaryLabel
        searchIcon.contentMode = .center
        fieldPill.addSubview(searchIcon)

        queryLabel.lineBreakMode = .byTruncatingHead
        fieldPill.addSubview(queryLabel)

        caretView.backgroundColor = .systemBlue
        caretView.layer.cornerRadius = 0.75
        fieldPill.addSubview(caretView)

        let clearConfig = UIImage.SymbolConfiguration(pointSize: 15, weight: .regular)
        clearButton.setImage(UIImage(systemName: "xmark.circle.fill", withConfiguration: clearConfig), for: .normal)
        clearButton.tintColor = .tertiaryLabel
        clearButton.isHidden = true
        clearButton.addAction(UIAction { [weak self] _ in self?.onClear?() }, for: .touchUpInside)
        fieldPill.addSubview(clearButton)

        emojiCollectionView.backgroundColor = .clear
        emojiCollectionView.showsHorizontalScrollIndicator = false
        emojiCollectionView.alwaysBounceHorizontal = true
        emojiCollectionView.dataSource = self
        emojiCollectionView.delegate = self
        emojiCollectionView.register(EmojiGridCell.self, forCellWithReuseIdentifier: EmojiGridCell.reuseIdentifier)
        if #available(iOS 26.0, *) {
            emojiCollectionView.topEdgeEffect.isHidden = true
            emojiCollectionView.bottomEdgeEffect.isHidden = true
            emojiCollectionView.leftEdgeEffect.isHidden = true
            emojiCollectionView.rightEdgeEffect.isHidden = true
        }
        addSubview(emojiCollectionView)

        emptyLabel.font = .systemFont(ofSize: 14, weight: .regular)
        emptyLabel.textColor = .secondaryLabel
        emptyLabel.textAlignment = .center
        emptyLabel.isHidden = true
        emptyLabel.isUserInteractionEnabled = false
        addSubview(emptyLabel)

        dividerView.backgroundColor = .barDivider
        dividerView.isHidden = true
        addSubview(dividerView)

        candidateBar.onSelect = { [weak self] candidate in
            self?.onSelectCandidate?(candidate)
        }
        candidateBar.isHidden = true
        addSubview(candidateBar)

        applyModel(previous: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil {
            startCaretAnimation()
        } else {
            caretView.layer.removeAllAnimations()
        }
    }

    private func startCaretAnimation() {
        caretView.layer.removeAnimation(forKey: "blink")
        let blink = CABasicAnimation(keyPath: "opacity")
        blink.fromValue = 1.0
        blink.toValue = 0.0
        blink.duration = 0.55
        blink.autoreverses = true
        blink.repeatCount = .infinity
        caretView.layer.add(blink, forKey: "blink")
    }

    private func applyModel(previous: Model?) {
        let isChinese = model.languageID.hasPrefix("zh")
        backButton.accessibilityLabel = isChinese ? "返回表情列表" : "Back to emojis"
        doneButton.setTitle(isChinese ? "完成" : "Done", for: .normal)
        clearButton.accessibilityLabel = isChinese ? "清除搜索" : "Clear search"
        emptyLabel.text = isChinese ? "无匹配表情" : "No Results"

        let hasText = !model.query.isEmpty || !model.markedText.isEmpty
        clearButton.isHidden = !hasText

        let font = UIFont.systemFont(ofSize: 15, weight: .regular)
        if hasText {
            let text = NSMutableAttributedString(
                string: model.query,
                attributes: [.font: font, .foregroundColor: UIColor.label]
            )
            if !model.markedText.isEmpty {
                text.append(NSAttributedString(
                    string: model.markedText,
                    attributes: [
                        .font: font,
                        .foregroundColor: UIColor.systemBlue,
                        .underlineStyle: NSUnderlineStyle.single.rawValue,
                    ]
                ))
            }
            queryLabel.attributedText = text
        } else {
            let placeholder = isChinese ? "搜索表情 / Search" : "Search Emoji"
            queryLabel.attributedText = NSAttributedString(
                string: placeholder,
                attributes: [.font: font, .foregroundColor: UIColor.secondaryLabel]
            )
        }

        if previous?.emojis != model.emojis {
            emojiCollectionView.reloadData()
            emojiCollectionView.contentOffset = .zero
        }
        emptyLabel.isHidden = !(hasText && model.emojis.isEmpty)

        candidateBar.isHidden = !model.showsCandidateStrip
        dividerView.isHidden = !model.showsCandidateStrip
        if model.showsCandidateStrip {
            candidateBar.model = CandidateBarView.Model(
                composingText: nil,
                candidates: model.candidates,
                emphasizesLeadingCandidate: !model.candidates.isEmpty,
                isSubtle: false
            )
        } else {
            candidateBar.model = CandidateBarView.Model()
        }
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let horizontalInset: CGFloat = 6
        let topPad: CGFloat = isCompactHeight ? 3 : 5
        let searchRowHeight: CGFloat = isCompactHeight ? 32 : 36
        let gap: CGFloat = isCompactHeight ? 2 : 4
        let emojiRowHeight: CGFloat = isCompactHeight ? 38 : 44
        let candidateRowHeight: CGFloat = model.showsCandidateStrip ? (isCompactHeight ? 30 : 34) : 0

        let backWidth: CGFloat = 32
        backButton.frame = CGRect(x: horizontalInset, y: topPad, width: backWidth, height: searchRowHeight)

        let doneWidth = max(48, ceil(doneButton.intrinsicContentSize.width) + 12)
        doneButton.frame = CGRect(
            x: bounds.width - horizontalInset - doneWidth,
            y: topPad,
            width: doneWidth,
            height: searchRowHeight
        )

        let pillX = backButton.frame.maxX + 2
        let pillWidth = max(0, doneButton.frame.minX - 6 - pillX)
        fieldPill.frame = CGRect(x: pillX, y: topPad, width: pillWidth, height: searchRowHeight)
        fieldPill.layer.cornerRadius = searchRowHeight / 2

        let iconWidth: CGFloat = 24
        searchIcon.frame = CGRect(x: 8, y: 0, width: iconWidth, height: searchRowHeight)

        let clearWidth: CGFloat = clearButton.isHidden ? 0 : 28
        clearButton.frame = CGRect(
            x: max(0, fieldPill.bounds.width - clearWidth - 4),
            y: 0,
            width: clearWidth,
            height: searchRowHeight
        )

        let textX = searchIcon.frame.maxX + 2
        let textMaxWidth = max(0, fieldPill.bounds.width - textX - clearWidth - 10)
        let hasText = !model.query.isEmpty || !model.markedText.isEmpty
        queryLabel.frame = CGRect(x: textX, y: 0, width: textMaxWidth, height: searchRowHeight)

        let caretHeight: CGFloat = 18
        let caretX: CGFloat
        if hasText, let attributed = queryLabel.attributedText {
            let measuredWidth = ceil(attributed.size().width)
            caretX = min(textX + measuredWidth + 1, textX + textMaxWidth)
        } else {
            caretX = textX
        }
        caretView.frame = CGRect(
            x: caretX,
            y: (searchRowHeight - caretHeight) / 2,
            width: 1.5,
            height: caretHeight
        )

        let emojiY = fieldPill.frame.maxY + gap
        let emojiFrame = CGRect(x: 0, y: emojiY, width: bounds.width, height: emojiRowHeight)
        emojiCollectionView.frame = emojiFrame
        emptyLabel.frame = emojiFrame

        if model.showsCandidateStrip {
            let scale = max(traitCollection.displayScale, 1)
            let hairline = 1 / scale
            dividerView.frame = CGRect(x: 12, y: emojiFrame.maxY, width: max(0, bounds.width - 24), height: hairline)
            candidateBar.frame = CGRect(x: 0, y: emojiFrame.maxY, width: bounds.width, height: candidateRowHeight)
        }
    }

    // MARK: - UICollectionViewDataSource & Delegate

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        model.emojis.count
    }

    func collectionView(
        _ collectionView: UICollectionView,
        cellForItemAt indexPath: IndexPath
    ) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(
            withReuseIdentifier: EmojiGridCell.reuseIdentifier,
            for: indexPath
        )
        if let cell = cell as? EmojiGridCell, model.emojis.indices.contains(indexPath.item) {
            let fontSize: CGFloat = isCompactHeight ? 25 : 29
            cell.configure(emoji: model.emojis[indexPath.item], fontSize: fontSize)
        }
        return cell
    }

    func collectionView(
        _ collectionView: UICollectionView,
        layout collectionViewLayout: UICollectionViewLayout,
        sizeForItemAt indexPath: IndexPath
    ) -> CGSize {
        let height = max(1, collectionView.bounds.height)
        return CGSize(width: isCompactHeight ? 40 : 44, height: height)
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard model.emojis.indices.contains(indexPath.item) else { return }
        onSelectEmoji?(model.emojis[indexPath.item])
    }
}
