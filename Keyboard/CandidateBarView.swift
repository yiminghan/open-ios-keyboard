import KeyboardCore
import UIKit

final class CandidateBarView: UIView, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
    struct Model: Equatable {
        var composingText: String?
        var candidates: [Candidate] = []
        var emphasizesLeadingCandidate = false
        var isSubtle = false
    }

    var model = Model() {
        didSet {
            guard model != oldValue else { return }
            reload(
                candidatesChanged: model.candidates != oldValue.candidates || model.isSubtle != oldValue.isSubtle,
                emphasisChanged: model.emphasizesLeadingCandidate != oldValue.emphasizesLeadingCandidate
            )
        }
    }

    var onSelect: ((Candidate) -> Void)?

    /// Visual gap between the bar's bottom edge and the keyboard grid below so content centers in the full top band.
    var bottomVisualGap: CGFloat = 0 {
        didSet {
            guard abs(bottomVisualGap - oldValue) > 0.01 else { return }
            setNeedsLayout()
        }
    }

    private static let minItemWidth: CGFloat = 44
    private static let itemHorizontalPadding: CGFloat = 20
    private static let maxComposingWidth: CGFloat = 104
    private static let contentCenterFromBottom: CGFloat = 21.5

    private let composingLabel = UILabel()
    private let collectionContainer = UIView()
    private let collectionView: UICollectionView
    private let fadeMaskLayer = CAGradientLayer()
    private var composingMaxWidthConstraint: NSLayoutConstraint?
    private var rowTopConstraint: NSLayoutConstraint?
    private var lastLayoutHeight: CGFloat = 0

    override init(frame: CGRect) {
        let flowLayout = UICollectionViewFlowLayout()
        flowLayout.scrollDirection = .horizontal
        flowLayout.minimumLineSpacing = 2
        flowLayout.minimumInteritemSpacing = 2
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: flowLayout)
        super.init(frame: frame)
        backgroundColor = .hitTestClear
        clipsToBounds = true

        composingLabel.font = .systemFont(ofSize: 15, weight: .medium)
        composingLabel.textColor = .secondaryLabel
        composingLabel.lineBreakMode = .byTruncatingHead
        composingLabel.setContentHuggingPriority(.required, for: .horizontal)
        composingLabel.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        composingLabel.isHidden = true

        collectionView.backgroundColor = .clear
        collectionView.showsHorizontalScrollIndicator = false
        collectionView.alwaysBounceHorizontal = true
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.register(CandidateCell.self, forCellWithReuseIdentifier: CandidateCell.reuseIdentifier)
        if #available(iOS 26.0, *) {
            // Prevent iOS 26 from blurring top-edge candidates under an assumed bar.
            collectionView.topEdgeEffect.isHidden = true
            collectionView.leftEdgeEffect.isHidden = true
            collectionView.rightEdgeEffect.isHidden = true
        }

        collectionContainer.backgroundColor = .clear
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionContainer.addSubview(collectionView)
        NSLayoutConstraint.activate([
            collectionView.leadingAnchor.constraint(equalTo: collectionContainer.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: collectionContainer.trailingAnchor),
            collectionView.topAnchor.constraint(equalTo: collectionContainer.topAnchor),
            collectionView.bottomAnchor.constraint(equalTo: collectionContainer.bottomAnchor),
        ])

        fadeMaskLayer.startPoint = CGPoint(x: 0, y: 0.5)
        fadeMaskLayer.endPoint = CGPoint(x: 1, y: 0.5)
        fadeMaskLayer.colors = [UIColor.black.cgColor, UIColor.black.cgColor, UIColor.clear.cgColor]

        let row = UIStackView(arrangedSubviews: [composingLabel, collectionContainer])
        row.axis = .horizontal
        row.spacing = 8
        row.isLayoutMarginsRelativeArrangement = true
        row.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 0, leading: 12, bottom: 0, trailing: 12)
        addSubview(row)

        let maxComposing = composingLabel.widthAnchor.constraint(lessThanOrEqualToConstant: Self.maxComposingWidth)
        let rowTop = row.topAnchor.constraint(equalTo: topAnchor)
        self.composingMaxWidthConstraint = maxComposing
        self.rowTopConstraint = rowTop
        row.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(equalTo: trailingAnchor),
            rowTop,
            row.bottomAnchor.constraint(equalTo: bottomAnchor),
            maxComposing,
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // Align with OneHandedBarButton (21.5pt above bottom) in tall wide-screen bars; otherwise center in [barTop, gridTop].
        let topOffset: CGFloat = if bounds.height > 40 {
            max(0, bounds.height - Self.contentCenterFromBottom * 2)
        } else {
            min(bottomVisualGap, max(0, bounds.height - 28))
        }
        if rowTopConstraint?.constant != topOffset {
            rowTopConstraint?.constant = topOffset
        }
        composingMaxWidthConstraint?.constant = min(Self.maxComposingWidth, max(60, bounds.width * 0.28))
        if abs(bounds.height - lastLayoutHeight) > 0.5 {
            lastLayoutHeight = bounds.height
            collectionView.collectionViewLayout.invalidateLayout()
        }
        updateFadeMask()
    }

    private func reload(candidatesChanged: Bool, emphasisChanged: Bool) {
        composingLabel.text = model.composingText
        composingLabel.isHidden = model.composingText?.isEmpty ?? true
        if candidatesChanged {
            collectionView.reloadData()
            collectionView.contentOffset = .zero
            collectionView.layoutIfNeeded()
        } else if emphasisChanged, !model.candidates.isEmpty {
            let offset = collectionView.contentOffset
            let first = IndexPath(item: 0, section: 0)
            collectionView.collectionViewLayout.invalidateLayout()
            collectionView.reconfigureItems(at: [first])
            collectionView.contentOffset = offset
        }
        updateFadeMask()
    }

    private func updateFadeMask() {
        let width = collectionContainer.bounds.width
        let height = collectionContainer.bounds.height
        let hasMoreRight = width > 0
            && collectionView.contentSize.width > width + 2
            && collectionView.contentOffset.x + width < collectionView.contentSize.width - 2
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if hasMoreRight {
            let fadeStart = max(0, (width - 14) / width)
            fadeMaskLayer.frame = CGRect(x: 0, y: 0, width: width, height: height)
            fadeMaskLayer.locations = [0, NSNumber(value: Double(fadeStart)), 1]
            collectionContainer.layer.mask = fadeMaskLayer
        } else {
            collectionContainer.layer.mask = nil
        }
        CATransaction.commit()
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        updateFadeMask()
    }

    private static let cjkPunctuationMarks: Set<String> = [
        "，", "。", "？", "！", "、", "：", "；", "……", "…", "～", "“", "”", "‘", "’", "（", "）", "《", "》", "—", "·",
    ]

    private static func title(for candidate: Candidate, emphasized: Bool, subtle: Bool) -> NSAttributedString {
        let weight: UIFont.Weight = emphasized ? .medium : .regular
        let font: UIFont = cjkPunctuationMarks.contains(candidate.text)
            ? KeyView.cjkPunctuationFont(ofSize: 19, weight: weight)
            : .systemFont(ofSize: 19, weight: weight)
        let color: UIColor = subtle ? .suggestionText : .label
        let title = NSMutableAttributedString(
            string: candidate.text,
            attributes: [
                .font: font,
                .foregroundColor: color,
            ]
        )
        if let annotation = candidate.annotation {
            title.append(NSAttributedString(
                string: " " + annotation,
                attributes: [.font: UIFont.systemFont(ofSize: 12), .foregroundColor: UIColor.secondaryLabel]
            ))
        }
        return title
    }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        model.candidates.count
    }

    func collectionView(
        _ collectionView: UICollectionView,
        cellForItemAt indexPath: IndexPath
    ) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(
            withReuseIdentifier: CandidateCell.reuseIdentifier,
            for: indexPath
        )
        if let cell = cell as? CandidateCell, model.candidates.indices.contains(indexPath.item) {
            let candidate = model.candidates[indexPath.item]
            let isLeading = indexPath.item == 0 && model.emphasizesLeadingCandidate
            let attributed = Self.title(for: candidate, emphasized: isLeading, subtle: model.isSubtle)
            cell.label.attributedText = attributed
            if candidate.annotation == nil && Self.cjkPunctuationMarks.contains(candidate.text),
               let font = attributed.attribute(.font, at: 0, effectiveRange: nil) as? UIFont {
                cell.opticalOffset = KeyView.opticalGlyphCenterOffset(for: candidate.text, font: font)
            } else {
                cell.opticalOffset = .zero
            }
            cell.accessibilityLabel = candidate.text
        }
        return cell
    }

    func collectionView(
        _ collectionView: UICollectionView,
        layout collectionViewLayout: UICollectionViewLayout,
        sizeForItemAt indexPath: IndexPath
    ) -> CGSize {
        guard model.candidates.indices.contains(indexPath.item) else { return .zero }
        let height = max(1, collectionView.bounds.height)
        // Spread the idle quick-punctuation strip evenly so all 8 marks fit without clipping on 393pt+ screens.
        if model.isSubtle, !model.candidates.isEmpty, collectionView.bounds.width > 0 {
            let spacing = (collectionViewLayout as? UICollectionViewFlowLayout)?.minimumInteritemSpacing ?? 0
            let totalSpacing = spacing * CGFloat(max(0, model.candidates.count - 1))
            let equalWidth = floor((collectionView.bounds.width - totalSpacing) / CGFloat(model.candidates.count))
            if equalWidth >= 36 {
                return CGSize(width: equalWidth, height: height)
            }
        }
        let isLeading = indexPath.item == 0 && model.emphasizesLeadingCandidate
        let width = max(
            Self.minItemWidth,
            ceil(Self.title(for: model.candidates[indexPath.item], emphasized: isLeading, subtle: model.isSubtle).size().width)
                + Self.itemHorizontalPadding
        )
        return CGSize(width: width, height: height)
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard model.candidates.indices.contains(indexPath.item) else { return }
        onSelect?(model.candidates[indexPath.item])
    }
}

private final class CandidateCell: UICollectionViewCell {
    static let reuseIdentifier = "candidate"

    let label = UILabel()
    var opticalOffset: CGPoint = .zero {
        didSet {
            guard opticalOffset != oldValue else { return }
            setNeedsLayout()
        }
    }
    private let highlightPill = UIView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        highlightPill.layer.cornerRadius = 8
        highlightPill.layer.cornerCurve = .continuous
        highlightPill.backgroundColor = .clear
        contentView.addSubview(highlightPill)

        label.textAlignment = .center
        contentView.addSubview(label)
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let pillInsetY: CGFloat = min(5, max(2, (contentView.bounds.height - 30) / 2))
        highlightPill.frame = contentView.bounds.insetBy(dx: 1, dy: pillInsetY)
        label.frame = contentView.bounds.offsetBy(dx: opticalOffset.x, dy: opticalOffset.y)
    }

    override var isHighlighted: Bool {
        didSet {
            highlightPill.backgroundColor = isHighlighted
                ? UIColor.label.withAlphaComponent(0.12)
                : .clear
        }
    }
}
