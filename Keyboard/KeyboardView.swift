import KeyboardCore
import UIKit

final class KeyboardView: UIView {
    var layout = KeyboardLayout(rows: []) {
        didSet {
            guard layout != oldValue else { return }
            if layout.hasSameStructure(as: oldValue) {
                // Restyle in place so active touches stay tracked (e.g. shift).
                updateKeys()
            } else {
                rebuildKeys()
            }
        }
    }

    var hitTestCharacterWeights: [Character: Double] = [:]

    var onKeyPress: ((KeyAction) -> Void)?

    var alternatives: [Candidate] {
        get { alternativesView.alternatives }
        set { alternativesView.alternatives = newValue }
    }

    var onSelectAlternative: ((Candidate) -> Void)? {
        get { alternativesView.onSelect }
        set { alternativesView.onSelect = newValue }
    }

    /// Real UIControl required by UIInputViewController.handleInputModeList(from:with:).
    let globeButton = UIButton(type: .custom)

    private struct TrackedTouch {
        var keyIndex: Int?
        var firesOnRelease: Bool
    }

    private static let standardKeySpacing = CGSize(width: 1, height: 1)
    private static let standardEdgeInsets = CGSize(width: 1, height: 0)
    private static let gridTopCornerRadius: CGFloat = 14
    private static let gridBottomCornerRadius: CGFloat = 22
    private static let repeatDelay: TimeInterval = 0.5
    private static let repeatInterval: TimeInterval = 0.1

    private let contentView = ContainerView()
    private var keys: [Key] = []
    private var keyViews: [KeyView] = []
    private var keyFrames: [KeyFrame] = []
    private let alternativesView = AlternativesListView()
    private let symbolGridView = SymbolGridView()
    private var trackedTouches: [UITouch: TrackedTouch] = [:]
    private var repeatTimer: Timer?

    private var keySpacing: CGSize {
        layout.style == .grid ? .zero : Self.standardKeySpacing
    }

    private var keyEdgeInsets: CGSize {
        layout.style == .grid ? .zero : Self.standardEdgeInsets
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        backgroundColor = .hitTestClear
        alternativesView.isHidden = true
        symbolGridView.isHidden = true
        symbolGridView.onSelect = { [weak self] symbol in
            self?.onKeyPress?(.character(symbol))
        }
        addSubview(contentView)
        contentView.addSubview(alternativesView)
        contentView.addSubview(symbolGridView)
        addSubview(globeButton)
        registerForTraitChanges([UITraitDisplayScale.self]) { (self: Self, _) in
            self.setNeedsLayout()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func rebuildKeys() {
        cancelTrackedTouches()
        keyViews.forEach { $0.removeFromSuperview() }
        keys = layout.keys.map(\.key)
        keyViews = keys.map { _ in KeyView() }
        keyViews.forEach { contentView.insertSubview($0, belowSubview: alternativesView) }
        updateKeys()
        // Update synchronously so touches arriving before layout hit-test the new keys.
        updateFrames()
    }

    private func updateKeys() {
        keys = layout.keys.map(\.key)
        let isGrid = layout.style == .grid
        let appearance: KeyView.Appearance = isGrid ? .grid : .keycap
        alternativesView.appearance = isGrid ? .grid : .keycap
        updateContainerAppearance()
        for (placement, view) in zip(layout.keys, keyViews) {
            let key = placement.key
            view.appearance = appearance
            view.showsLeadingDivider = isGrid && placement.frame.minX > 0
            view.showsTopDivider = isGrid && placement.frame.minY > 0
            view.content = switch key.label {
            case .text(let text): .text(text, size: Self.fontSize(for: key.labelSize))
            case .symbol(let name): .symbol(name)
            }
            view.secondaryText = key.secondaryLabel
            view.style = switch key.style {
            case .character: .character
            case .modifier: .modifier
            case .prominent: .prominent
            }
        }
    }

    private func updateContainerAppearance() {
        if layout.style == .grid {
            contentView.clipsToBounds = true
            if #available(iOS 26.0, *) {
                contentView.cornerConfiguration = .uniformTopRadius(
                    .fixed(Self.gridTopCornerRadius),
                    bottomLeftRadius: .containerConcentric(minimum: Self.gridBottomCornerRadius),
                    bottomRightRadius: .containerConcentric(minimum: Self.gridBottomCornerRadius)
                )
            } else {
                contentView.layer.cornerRadius = Self.gridTopCornerRadius
                contentView.layer.cornerCurve = .continuous
            }
        } else {
            contentView.clipsToBounds = false
            if #available(iOS 26.0, *) {
                contentView.cornerConfiguration = .corners(radius: .fixed(0))
            } else {
                contentView.layer.cornerRadius = 0
            }
        }
    }

    private static func fontSize(for size: Key.LabelSize) -> CGFloat {
        switch size {
        case .large: 25
        case .medium: 22
        case .small: 16
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        updateFrames()
    }

    private func updateFrames() {
        let isGrid = layout.style == .grid
        contentView.frame = bounds

        let spacing = keySpacing
        let edgeInsets = keyEdgeInsets
        keyFrames = KeyboardGeometry.frames(for: layout, in: bounds.size, keySpacing: spacing, edgeInsets: edgeInsets)
        for (frame, view) in zip(keyFrames, keyViews) {
            view.frame = isGrid ? pixelSnapped(frame.visualFrame) : frame.visualFrame
        }
        if let globe = keyFrames.first(where: { $0.key.action == .globe }) {
            globeButton.frame = globe.touchFrame
            globeButton.isHidden = false
        } else {
            globeButton.isHidden = true
        }
        if let frame = KeyboardGeometry.alternativesFrame(
            for: layout,
            in: bounds.size,
            keySpacing: spacing,
            edgeInsets: edgeInsets
        ) {
            alternativesView.visibleRowCount = max(1, Int(layout.alternativesFrame?.height ?? 4))
            alternativesView.frame = isGrid ? pixelSnapped(frame) : frame
            alternativesView.isHidden = false
        } else {
            alternativesView.isHidden = true
        }
        if let symbolGrid = layout.symbolGrid,
           let frame = KeyboardGeometry.symbolGridFrame(
               for: layout,
               in: bounds.size,
               keySpacing: spacing,
               edgeInsets: edgeInsets
           ) {
            symbolGridView.columnCount = symbolGrid.columns
            symbolGridView.visibleRowCount = max(1, Int(symbolGrid.frame.height))
            symbolGridView.showsLeadingDivider = isGrid && symbolGrid.frame.minX > 0
            symbolGridView.showsTopDivider = isGrid && symbolGrid.frame.minY > 0
            symbolGridView.symbols = symbolGrid.symbols
            symbolGridView.frame = isGrid ? pixelSnapped(frame) : frame
            symbolGridView.isHidden = false
        } else {
            symbolGridView.isHidden = true
        }
    }

    private func pixelSnapped(_ rect: CGRect) -> CGRect {
        let scale = max(traitCollection.displayScale, 1)
        let minX = (rect.minX * scale).rounded() / scale
        let minY = (rect.minY * scale).rounded() / scale
        let maxX = (rect.maxX * scale).rounded() / scale
        let maxY = (rect.maxY * scale).rounded() / scale
        return CGRect(x: minX, y: minY, width: max(0, maxX - minX), height: max(0, maxY - minY))
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        commitTrackedTouches()
        for touch in touches {
            let index = keyIndex(at: touch.location(in: self))
            let isBackspace = index.map { keys[$0].action == .backspace } ?? false
            trackedTouches[touch] = TrackedTouch(keyIndex: index, firesOnRelease: !isBackspace)
            setHighlighted(true, at: index)
            if isBackspace {
                onKeyPress?(.backspace)
                startRepeatingBackspace()
            }
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            guard let tracked = trackedTouches[touch] else { continue }
            let index = keyIndex(at: touch.location(in: self))
            guard index != tracked.keyIndex else { continue }
            if !tracked.firesOnRelease {
                stopRepeatingBackspace()
            }
            setHighlighted(false, at: tracked.keyIndex)
            setHighlighted(true, at: index)
            trackedTouches[touch] = TrackedTouch(keyIndex: index, firesOnRelease: true)
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            release(touch, fires: true)
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            release(touch, fires: false)
        }
    }

    private func release(_ touch: UITouch, fires: Bool) {
        guard let tracked = trackedTouches.removeValue(forKey: touch) else { return }
        setHighlighted(false, at: tracked.keyIndex)
        if !tracked.firesOnRelease {
            stopRepeatingBackspace()
        } else if fires, let index = tracked.keyIndex {
            // Invoke last: may mutate layout and rebuild keys re-entrantly.
            onKeyPress?(keys[index].action)
        }
    }

    private func commitTrackedTouches() {
        for touch in Array(trackedTouches.keys) {
            release(touch, fires: true)
        }
    }

    private func cancelTrackedTouches() {
        for touch in Array(trackedTouches.keys) {
            release(touch, fires: false)
        }
    }

    private func keyIndex(at point: CGPoint) -> Int? {
        KeyboardGeometry.keyIndex(at: point, in: keyFrames, characterWeights: hitTestCharacterWeights)
    }

    private func setHighlighted(_ isHighlighted: Bool, at index: Int?) {
        guard let index, keyViews.indices.contains(index) else { return }
        keyViews[index].isHighlighted = isHighlighted
    }

    private func startRepeatingBackspace() {
        stopRepeatingBackspace()
        let timer = Timer(
            fire: Date(timeIntervalSinceNow: Self.repeatDelay),
            interval: Self.repeatInterval,
            repeats: true
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.onKeyPress?(.backspace)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        repeatTimer = timer
    }

    private func stopRepeatingBackspace() {
        repeatTimer?.invalidate()
        repeatTimer = nil
    }
}

private final class ContainerView: UIView {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        return hit === self ? nil : hit
    }
}
