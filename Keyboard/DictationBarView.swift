import KeyboardCore
import UIKit

final class DictationMicButton: UIButton {
    var isWarm = false {
        didSet {
            guard isWarm != oldValue else { return }
            warmDot.isHidden = !isWarm
        }
    }

    var isListening = false {
        didSet {
            guard isListening != oldValue else { return }
            updateAppearance()
        }
    }

    override var isHighlighted: Bool {
        didSet { updateAppearance() }
    }

    private static let contentCenterFromBottom: CGFloat = 21.5
    private let warmDot = UIView()

    init(action: @escaping () -> Void) {
        super.init(frame: .zero)
        layer.cornerRadius = 8
        layer.cornerCurve = .continuous
        accessibilityLabel = "Voice Dictation"

        warmDot.backgroundColor = .systemGreen
        warmDot.layer.cornerRadius = 3
        warmDot.isUserInteractionEnabled = false
        warmDot.isHidden = true
        addSubview(warmDot)

        addAction(UIAction { _ in action() }, for: .touchUpInside)
        updateAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let targetY = bounds.height > 40 ? bounds.height - Self.contentCenterFromBottom : bounds.midY
        if let imageView {
            imageView.center = CGPoint(x: bounds.midX, y: targetY)
            warmDot.frame = CGRect(
                x: imageView.frame.maxX - 1,
                y: imageView.frame.minY - 1,
                width: 6,
                height: 6
            )
        }
    }

    private func updateAppearance() {
        let symbolName = isListening ? "stop.circle.fill" : "mic.fill"
        let config = UIImage.SymbolConfiguration(pointSize: 16, weight: .medium)
        setImage(UIImage(systemName: symbolName, withConfiguration: config), for: .normal)
        if isListening {
            tintColor = .systemRed
            backgroundColor = UIColor.systemRed.withAlphaComponent(isHighlighted ? 0.24 : 0.14)
        } else {
            tintColor = isHighlighted ? .label : .secondaryLabel
            backgroundColor = isHighlighted ? UIColor.label.withAlphaComponent(0.12) : .hitTestClear
        }
    }
}

final class DictationBarView: UIView {
    enum Mode: Equatable {
        case hidden
        case listening(partialText: String, audioLevel: Float)
        case processing(status: String)
        case revertCleanup
        case notice(message: String, isError: Bool)
        /// Not listening yet. Tapping starts.
        case prompt(message: String, buttonTitle: String?)
        case actionResult(message: String, isError: Bool, canUndo: Bool)
    }

    /// Red marks dictation, which types. Quick Actions use blue.
    var accentColor: UIColor = .systemRed {
        didSet {
            waveformBars.forEach { $0.backgroundColor = accentColor }
            applyMode()
        }
    }

    var listeningPlaceholder = "Listening…"

    var mode: Mode = .hidden {
        didSet {
            guard mode != oldValue else { return }
            applyMode()
        }
    }

    var onStop: (() -> Void)?
    var onCancel: (() -> Void)?
    var onUseRaw: (() -> Void)?
    var onDismissBanner: (() -> Void)?
    var onPrompt: (() -> Void)?
    var onUndoAction: (() -> Void)?

    private static let contentCenterFromBottom: CGFloat = 21.5
    private let pillView = UIView()
    private let statusDot = UIView()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let waveformBars: [UIView] = (0..<6).map { _ in UIView() }
    private let waveformStack = UIStackView()
    private let statusLabel = UILabel()
    private let primaryActionButton = UIButton(type: .system)
    private let secondaryActionButton = UIButton(type: .system)

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear

        pillView.layer.cornerRadius = 12
        pillView.layer.cornerCurve = .continuous
        pillView.backgroundColor = UIColor.secondarySystemBackground.withAlphaComponent(0.92)
        addSubview(pillView)

        statusDot.layer.cornerRadius = 4
        statusDot.backgroundColor = .systemRed
        pillView.addSubview(statusDot)

        spinner.hidesWhenStopped = true
        pillView.addSubview(spinner)

        waveformStack.axis = .horizontal
        waveformStack.alignment = .center
        waveformStack.spacing = 2.5
        for bar in waveformBars {
            bar.backgroundColor = .systemRed
            bar.layer.cornerRadius = 1.5
            bar.translatesAutoresizingMaskIntoConstraints = false
            bar.widthAnchor.constraint(equalToConstant: 3).isActive = true
            bar.heightAnchor.constraint(equalToConstant: 14).isActive = true
            waveformStack.addArrangedSubview(bar)
        }
        pillView.addSubview(waveformStack)

        statusLabel.font = .systemFont(ofSize: 14, weight: .medium)
        statusLabel.textColor = .label
        pillView.addSubview(statusLabel)

        secondaryActionButton.titleLabel?.font = .systemFont(ofSize: 13, weight: .medium)
        secondaryActionButton.tintColor = .secondaryLabel
        secondaryActionButton.accessibilityLabel = "Dismiss"
        secondaryActionButton.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            switch self.mode {
            case .listening, .processing, .prompt:
                self.onCancel?()
            case .revertCleanup, .notice, .actionResult:
                self.onDismissBanner?()
            case .hidden:
                break
            }
        }, for: .touchUpInside)
        pillView.addSubview(secondaryActionButton)

        primaryActionButton.titleLabel?.font = .systemFont(ofSize: 13, weight: .semibold)
        primaryActionButton.layer.cornerRadius = 8
        primaryActionButton.layer.cornerCurve = .continuous
        primaryActionButton.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            switch self.mode {
            case .listening:
                self.onStop?()
            case .revertCleanup:
                self.onUseRaw?()
            case .notice:
                self.onDismissBanner?()
            case .prompt:
                self.onPrompt?()
            case .actionResult:
                self.onUndoAction?()
            case .processing, .hidden:
                break
            }
        }, for: .touchUpInside)
        pillView.addSubview(primaryActionButton)

        applyMode()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let centerY = bounds.height > 40 ? bounds.height - Self.contentCenterFromBottom : bounds.midY
        let pillH = min(34, max(26, bounds.height - 6))
        pillView.frame = CGRect(
            x: 8,
            y: centerY - pillH / 2,
            width: max(0, bounds.width - 16),
            height: pillH
        )

        let h = pillView.bounds.height
        let w = pillView.bounds.width
        var leftX: CGFloat = 10
        var rightX: CGFloat = w - 8

        if !primaryActionButton.isHidden {
            let size = primaryActionButton.intrinsicContentSize
            let bw = max(56, ceil(size.width) + 20)
            let bh = min(h - 6, max(24, ceil(size.height) + 6))
            primaryActionButton.frame = CGRect(x: rightX - bw, y: (h - bh) / 2, width: bw, height: bh)
            rightX = primaryActionButton.frame.minX - 6
        }

        if !secondaryActionButton.isHidden {
            let bw: CGFloat = 28
            secondaryActionButton.frame = CGRect(x: rightX - bw, y: (h - 28) / 2, width: bw, height: 28)
            rightX = secondaryActionButton.frame.minX - 6
        }

        if !spinner.isHidden {
            spinner.frame = CGRect(x: leftX, y: (h - 20) / 2, width: 20, height: 20)
            leftX += 26
        } else if !waveformStack.isHidden {
            let wfW: CGFloat = 30
            waveformStack.frame = CGRect(x: leftX, y: (h - 16) / 2, width: wfW, height: 16)
            leftX += wfW + 8
        } else if !statusDot.isHidden {
            statusDot.frame = CGRect(x: leftX, y: (h - 8) / 2, width: 8, height: 8)
            leftX += 14
        }

        statusLabel.frame = CGRect(
            x: leftX,
            y: 0,
            width: max(0, rightX - leftX),
            height: h
        )
    }

    private func applyMode() {
        // Live words matter most at the end, messages at the start.
        statusLabel.lineBreakMode = if case .listening = mode { .byTruncatingHead } else { .byTruncatingTail }
        switch mode {
        case .hidden:
            isHidden = true
            spinner.stopAnimating()

        case .listening(let partialText, let audioLevel):
            isHidden = false
            spinner.stopAnimating()
            spinner.isHidden = true
            statusDot.isHidden = true
            waveformStack.isHidden = false
            updateWaveform(level: audioLevel)

            statusLabel.textColor = .label
            statusLabel.text = partialText.isEmpty ? listeningPlaceholder : partialText

            secondaryActionButton.isHidden = false
            secondaryActionButton.setImage(
                UIImage(systemName: "xmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)),
                for: .normal
            )
            secondaryActionButton.setTitle(nil, for: .normal)

            primaryActionButton.isHidden = false
            primaryActionButton.setTitle("Done", for: .normal)
            primaryActionButton.setTitleColor(.white, for: .normal)
            primaryActionButton.backgroundColor = accentColor

        case .processing(let status):
            isHidden = false
            statusDot.isHidden = true
            waveformStack.isHidden = true
            spinner.isHidden = false
            spinner.startAnimating()

            statusLabel.textColor = .secondaryLabel
            statusLabel.text = status

            secondaryActionButton.isHidden = false
            secondaryActionButton.setImage(
                UIImage(systemName: "xmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)),
                for: .normal
            )
            secondaryActionButton.setTitle(nil, for: .normal)
            primaryActionButton.isHidden = true

        case .revertCleanup:
            isHidden = false
            spinner.stopAnimating()
            spinner.isHidden = true
            waveformStack.isHidden = true
            statusDot.isHidden = false
            statusDot.backgroundColor = .systemPurple

            statusLabel.textColor = .label
            statusLabel.text = "Polished"

            secondaryActionButton.isHidden = false
            secondaryActionButton.setImage(
                UIImage(systemName: "xmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold)),
                for: .normal
            )
            secondaryActionButton.setTitle(nil, for: .normal)

            primaryActionButton.isHidden = false
            primaryActionButton.setTitle("Use Raw", for: .normal)
            primaryActionButton.setTitleColor(.systemBlue, for: .normal)
            primaryActionButton.backgroundColor = UIColor.systemBlue.withAlphaComponent(0.14)

        case .notice(let message, let isError):
            isHidden = false
            spinner.stopAnimating()
            spinner.isHidden = true
            waveformStack.isHidden = true
            statusDot.isHidden = false
            statusDot.backgroundColor = isError ? .systemRed : .systemBlue

            statusLabel.textColor = isError ? .systemRed : .label
            statusLabel.text = message

            secondaryActionButton.isHidden = false
            secondaryActionButton.setImage(
                UIImage(systemName: "xmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold)),
                for: .normal
            )
            secondaryActionButton.setTitle(nil, for: .normal)
            primaryActionButton.isHidden = true

        case .prompt(let message, let buttonTitle):
            isHidden = false
            spinner.stopAnimating()
            spinner.isHidden = true
            waveformStack.isHidden = true
            statusDot.isHidden = false
            statusDot.backgroundColor = accentColor
            statusLabel.textColor = .secondaryLabel
            statusLabel.text = message
            secondaryActionButton.isHidden = false
            secondaryActionButton.setImage(
                UIImage(systemName: "xmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)),
                for: .normal
            )
            secondaryActionButton.setTitle(nil, for: .normal)
            primaryActionButton.isHidden = buttonTitle == nil
            primaryActionButton.setTitle(buttonTitle, for: .normal)
            primaryActionButton.setTitleColor(.white, for: .normal)
            primaryActionButton.backgroundColor = accentColor

        case .actionResult(let message, let isError, let canUndo):
            isHidden = false
            spinner.stopAnimating()
            spinner.isHidden = true
            waveformStack.isHidden = true
            statusDot.isHidden = false
            statusDot.backgroundColor = isError ? .systemRed : .systemGreen
            statusLabel.textColor = isError ? .systemRed : .label
            statusLabel.text = message
            secondaryActionButton.isHidden = false
            secondaryActionButton.setImage(
                UIImage(systemName: "xmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold)),
                for: .normal
            )
            secondaryActionButton.setTitle(nil, for: .normal)
            primaryActionButton.isHidden = !canUndo
            primaryActionButton.setTitle("Undo", for: .normal)
            primaryActionButton.setTitleColor(.systemBlue, for: .normal)
            primaryActionButton.backgroundColor = UIColor.systemBlue.withAlphaComponent(0.14)
        }
        setNeedsLayout()
    }

    private func updateWaveform(level: Float) {
        let weights: [CGFloat] = [0.45, 0.78, 1.0, 0.9, 0.7, 0.42]
        let clamped = CGFloat(max(0, min(1, level)))
        for (idx, bar) in waveformBars.enumerated() {
            let scaleY = max(0.22, min(1.0, clamped * weights[idx] + 0.18))
            bar.transform = CGAffineTransform(scaleX: 1, y: scaleY)
        }
    }
}
