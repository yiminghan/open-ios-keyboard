import UIKit

final class SymbolGridView: UIView, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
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
            collectionView.collectionViewLayout.invalidateLayout()
        }
    }

    var visibleRowCount: Int = 4 {
        didSet {
            guard visibleRowCount != oldValue else { return }
            collectionView.collectionViewLayout.invalidateLayout()
        }
    }

    var onSelect: ((String) -> Void)?

    private let collectionView: UICollectionView
    private var lastBoundsSize: CGSize = .zero

    override init(frame: CGRect) {
        let layout = UICollectionViewFlowLayout()
        layout.scrollDirection = .vertical
        layout.minimumLineSpacing = 0
        layout.minimumInteritemSpacing = 0
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        super.init(frame: frame)
        backgroundColor = .gridCharacterKey
        clipsToBounds = true

        collectionView.backgroundColor = .clear
        collectionView.showsVerticalScrollIndicator = true
        collectionView.alwaysBounceVertical = true
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.register(SymbolCell.self, forCellWithReuseIdentifier: SymbolCell.reuseIdentifier)
        if #available(iOS 26.0, *) {
            collectionView.topEdgeEffect.isHidden = true
            collectionView.bottomEdgeEffect.isHidden = true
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
        if bounds.size != lastBoundsSize {
            lastBoundsSize = bounds.size
            collectionView.collectionViewLayout.invalidateLayout()
        }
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
            cell.label.text = symbol
            cell.accessibilityLabel = symbol
        }
        return cell
    }

    func collectionView(
        _ collectionView: UICollectionView,
        layout collectionViewLayout: UICollectionViewLayout,
        sizeForItemAt indexPath: IndexPath
    ) -> CGSize {
        let columns = max(1, columnCount)
        let rows = max(1, visibleRowCount)
        let column = indexPath.item % columns
        let left = floor(CGFloat(column) * collectionView.bounds.width / CGFloat(columns))
        let right = floor(CGFloat(column + 1) * collectionView.bounds.width / CGFloat(columns))
        let height = collectionView.bounds.height / CGFloat(rows)
        return CGSize(width: max(1, right - left), height: max(1, height))
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard symbols.indices.contains(indexPath.item) else { return }
        onSelect?(symbols[indexPath.item])
    }
}

private final class SymbolCell: UICollectionViewCell {
    static let reuseIdentifier = "symbol"

    let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.backgroundColor = .gridCharacterKey
        contentView.layer.borderWidth = 0.5

        label.textAlignment = .center
        label.font = .systemFont(ofSize: 22)
        label.textColor = .label
        label.frame = contentView.bounds
        label.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        contentView.addSubview(label)

        isAccessibilityElement = true
        accessibilityTraits = .button

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.updateBorderColor()
        }
        updateBorderColor()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isHighlighted: Bool {
        didSet {
            contentView.backgroundColor = isHighlighted ? .gridHighlightedKey : .gridCharacterKey
        }
    }

    private func updateBorderColor() {
        contentView.layer.borderColor = UIColor.gridHairline.resolvedColor(with: traitCollection).cgColor
    }
}
