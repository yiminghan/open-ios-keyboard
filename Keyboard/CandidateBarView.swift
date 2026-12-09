import KeyboardCore
import UIKit

final class CandidateBarView: UIView, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
    struct Model: Equatable {
        var composingText: String?
        var candidates: [Candidate] = []
    }

    var model = Model() {
        didSet {
            guard model != oldValue else { return }
            reload(candidatesChanged: model.candidates != oldValue.candidates)
        }
    }

    var onSelect: ((Candidate) -> Void)?

    private static let minItemWidth: CGFloat = 40
    private static let itemHorizontalPadding: CGFloat = 20

    private let composingLabel = UILabel()
    private let collectionView: UICollectionView

    override init(frame: CGRect) {
        let flowLayout = UICollectionViewFlowLayout()
        flowLayout.scrollDirection = .horizontal
        flowLayout.minimumLineSpacing = 0
        flowLayout.minimumInteritemSpacing = 0
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: flowLayout)
        super.init(frame: frame)
        backgroundColor = .hitTestClear
        clipsToBounds = true

        composingLabel.font = .systemFont(ofSize: 15)
        composingLabel.textColor = .secondaryLabel
        composingLabel.setContentHuggingPriority(.required, for: .horizontal)
        composingLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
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

        let row = UIStackView(arrangedSubviews: [composingLabel, collectionView])
        row.axis = .horizontal
        row.spacing = 8
        row.isLayoutMarginsRelativeArrangement = true
        row.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 0)
        addSubview(row)

        row.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.topAnchor.constraint(equalTo: topAnchor),
            row.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func reload(candidatesChanged: Bool) {
        composingLabel.text = model.composingText
        composingLabel.isHidden = model.composingText?.isEmpty ?? true
        guard candidatesChanged else { return }
        collectionView.reloadData()
        collectionView.contentOffset = .zero
    }

    private static func title(for candidate: Candidate) -> NSAttributedString {
        let title = NSMutableAttributedString(
            string: candidate.text,
            attributes: [.font: UIFont.systemFont(ofSize: 20), .foregroundColor: UIColor.label]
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
            cell.label.attributedText = Self.title(for: candidate)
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
        let width = max(
            Self.minItemWidth,
            ceil(Self.title(for: model.candidates[indexPath.item]).size().width) + Self.itemHorizontalPadding
        )
        return CGSize(width: width, height: max(1, collectionView.bounds.height))
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard model.candidates.indices.contains(indexPath.item) else { return }
        onSelect?(model.candidates[indexPath.item])
    }
}

private final class CandidateCell: UICollectionViewCell {
    static let reuseIdentifier = "candidate"

    let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        label.textAlignment = .center
        label.frame = contentView.bounds
        label.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        contentView.addSubview(label)
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isHighlighted: Bool {
        didSet { label.alpha = isHighlighted ? 0.4 : 1 }
    }
}
