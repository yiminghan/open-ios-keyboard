import KeyboardCore
import UIKit

/// The input method's alternatives as a list that scrolls up and down, drawn
/// like one tall key. A 9-key pinyin method lists the ways to read the next
/// syllable here, in the column the punctuation keys otherwise have.
final class AlternativesListView: UIView {
    var alternatives: [Candidate] = [] {
        didSet {
            guard alternatives != oldValue else { return }
            reload()
        }
    }

    var onSelect: ((Candidate) -> Void)?

    private static let rowHeight: CGFloat = 36

    private let scrollView = UIScrollView()
    private let stackView = UIStackView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .modifierKey
        layer.cornerRadius = 5
        layer.cornerCurve = .continuous
        clipsToBounds = true

        scrollView.showsVerticalScrollIndicator = false
        scrollView.alwaysBounceVertical = true
        if #available(iOS 26.0, *) {
            // See `CandidateBarView`: no blur where the list meets its edges.
            scrollView.topEdgeEffect.isHidden = true
            scrollView.bottomEdgeEffect.isHidden = true
        }
        stackView.axis = .vertical
        scrollView.addSubview(stackView)
        addSubview(scrollView)

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        stackView.translatesAutoresizingMaskIntoConstraints = false
        let content = scrollView.contentLayoutGuide
        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
            stackView.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stackView.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stackView.topAnchor.constraint(equalTo: content.topAnchor),
            stackView.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            stackView.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func reload() {
        stackView.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for alternative in alternatives {
            stackView.addArrangedSubview(makeButton(for: alternative))
        }
        scrollView.contentOffset = .zero
    }

    private func makeButton(for alternative: Candidate) -> UIButton {
        let button = UIButton(type: .custom, primaryAction: UIAction { [weak self] _ in
            self?.onSelect?(alternative)
        })
        button.setTitle(alternative.text, for: .normal)
        button.setTitleColor(.label, for: .normal)
        button.setTitleColor(.secondaryLabel, for: .highlighted)
        button.titleLabel?.font = .systemFont(ofSize: 17)
        button.titleLabel?.adjustsFontSizeToFitWidth = true
        button.titleLabel?.minimumScaleFactor = 0.6
        button.accessibilityLabel = alternative.text
        button.heightAnchor.constraint(equalToConstant: Self.rowHeight).isActive = true
        return button
    }
}
