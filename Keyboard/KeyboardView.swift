import KeyboardCore
import UIKit

/// Draws the keys and turns touches into key presses.
///
/// Touches are tracked here rather than by a control per key, so that a press
/// in the gap between keys still counts, a finger can slide to another key
/// before lifting, and a second finger landing commits the first key, which is
/// what fast two-thumb typing needs.
final class KeyboardView: UIView {
    /// The keys to show, exactly as the active input method describes them.
    var layout = KeyboardLayout(rows: []) {
        didSet {
            guard layout != oldValue else { return }
            if layout.hasSameStructure(as: oldValue) {
                // Only the look changed (shift, say). Restyling in place keeps
                // the touches that are down.
                updateKeys()
            } else {
                rebuildKeys()
            }
        }
    }

    /// How likely each character is to be typed next. A likely character's
    /// key takes touches that land just outside it. Nothing is drawn
    /// differently, so a change needs nothing redrawn.
    var characterWeights: [Character: Double] = [:]

    var onKeyPress: ((KeyAction) -> Void)?

    /// The input method's alternatives, listed in the room the layout leaves
    /// for them. Not shown if the layout leaves none.
    var alternatives: [Candidate] {
        get { alternativesView.alternatives }
        set { alternativesView.alternatives = newValue }
    }

    var onSelectAlternative: ((Candidate) -> Void)? {
        get { alternativesView.onSelect }
        set { alternativesView.onSelect = newValue }
    }

    /// Sits over the globe key. The system's input-mode switcher needs a real
    /// control and its touch events, so the owner adds its target here.
    let globeButton = UIButton(type: .custom)

    private struct TrackedTouch {
        /// Index of the key under the finger, if any.
        var keyIndex: Int?
        var firesOnRelease: Bool
    }

    private static let keySpacing = CGSize(width: 6, height: 11)
    private static let repeatDelay: TimeInterval = 0.5
    private static let repeatInterval: TimeInterval = 0.1

    private var keys: [Key] = []
    private var keyViews: [KeyView] = []
    private var keyFrames: [KeyFrame] = []
    private let alternativesView = AlternativesListView()
    private var trackedTouches: [UITouch: TrackedTouch] = [:]
    private var repeatTimer: Timer?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        // iOS does not deliver touches that land on a fully transparent part of
        // a keyboard extension, so without this the gaps between keys are dead.
        backgroundColor = UIColor(white: 1, alpha: 0.001)
        alternativesView.isHidden = true
        addSubview(alternativesView)
        addSubview(globeButton)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - Keys

    private func rebuildKeys() {
        cancelTrackedTouches()
        keyViews.forEach { $0.removeFromSuperview() }
        keys = layout.keys.map(\.key)
        keyViews = keys.map { _ in KeyView() }
        keyViews.forEach { insertSubview($0, belowSubview: globeButton) }
        updateKeys()
        // Right away rather than at the next layout pass: a touch can arrive
        // before then, and must be matched against the new keys.
        updateFrames()
    }

    private func updateKeys() {
        keys = layout.keys.map(\.key)
        for (key, view) in zip(keys, keyViews) {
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
        keyFrames = KeyboardGeometry.frames(for: layout, in: bounds.size, keySpacing: Self.keySpacing)
        for (frame, view) in zip(keyFrames, keyViews) {
            view.frame = frame.visualFrame
        }
        if let globe = keyFrames.first(where: { $0.key.action == .globe }) {
            globeButton.frame = globe.touchFrame
            globeButton.isHidden = false
        } else {
            globeButton.isHidden = true
        }
        if let frame = KeyboardGeometry.alternativesFrame(for: layout, in: bounds.size, keySpacing: Self.keySpacing) {
            alternativesView.frame = frame
            alternativesView.isHidden = false
        } else {
            alternativesView.isHidden = true
        }
    }

    // MARK: - Touches

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        // A new finger commits whatever the other fingers are holding.
        for touch in Array(trackedTouches.keys) {
            release(touch, fires: true)
        }
        for touch in touches {
            let index = keyIndex(at: touch.location(in: self))
            let isBackspace = index.map { keys[$0].action == .backspace } ?? false
            trackedTouches[touch] = TrackedTouch(keyIndex: index, firesOnRelease: !isBackspace)
            setHighlighted(true, at: index)
            if isBackspace {
                // Backspace acts on touch down and repeats while held.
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
            // This can change the model and rebuild the keys, so it goes last.
            onKeyPress?(keys[index].action)
        }
    }

    private func cancelTrackedTouches() {
        for touch in Array(trackedTouches.keys) {
            release(touch, fires: false)
        }
    }

    private func keyIndex(at point: CGPoint) -> Int? {
        KeyboardGeometry.keyIndex(at: point, in: keyFrames, characterWeights: characterWeights)
    }

    private func setHighlighted(_ isHighlighted: Bool, at index: Int?) {
        guard let index, keyViews.indices.contains(index) else { return }
        keyViews[index].isHighlighted = isHighlighted
    }

    // MARK: - Backspace repeat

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
