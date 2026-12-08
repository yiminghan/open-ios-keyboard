import KeyboardCore
import UIKit

/// Draws the keys and turns touches into key presses.
///
/// Touches are tracked here rather than by a control per key, so that a press
/// in the gap between keys still counts, a finger can slide to another key
/// before lifting, and a second finger landing commits the first key, which is
/// what fast two-thumb typing needs.
final class KeyboardView: UIView {
    struct Model: Equatable {
        var rows: [[KeySlot]] = []
        var shift: KeyboardEngine.ShiftState = .off
        var returnKeyTitle = "return"
        var returnKeyIsProminent = false
        /// How likely each letter is to be typed next. A likely letter takes
        /// touches that land just outside its key. Nothing is drawn
        /// differently.
        var characterWeights: [Character: Double] = [:]
    }

    var model = Model() {
        didSet {
            // The weights change on nearly every key press and are not drawn,
            // so a change to them alone needs nothing done.
            var drawn = oldValue
            drawn.characterWeights = model.characterWeights
            guard model != drawn else { return }
            if model.rows != oldValue.rows {
                rebuildKeys()
            } else {
                updateKeys()
            }
        }
    }

    var onKeyPress: ((Key) -> Void)?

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
    private var trackedTouches: [UITouch: TrackedTouch] = [:]
    private var repeatTimer: Timer?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        // iOS does not deliver touches that land on a fully transparent part of
        // a keyboard extension, so without this the gaps between keys are dead.
        backgroundColor = UIColor(white: 1, alpha: 0.001)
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
        keys = model.rows.flatMap { $0.map(\.key) }
        keyViews = keys.map { _ in KeyView() }
        keyViews.forEach { insertSubview($0, belowSubview: globeButton) }
        updateKeys()
        setNeedsLayout()
    }

    private func updateKeys() {
        for (key, view) in zip(keys, keyViews) {
            (view.content, view.style) = appearance(of: key)
        }
    }

    private func appearance(of key: Key) -> (KeyView.Content, KeyView.Style) {
        switch key {
        case .character(let character):
            let isUppercase = model.shift != .off
            return (.text(isUppercase ? character.uppercased() : character, size: isUppercase ? 22 : 25), .character)
        case .shift:
            switch model.shift {
            case .off: return (.symbol("shift"), .modifier)
            case .on: return (.symbol("shift.fill"), .character)
            case .locked: return (.symbol("capslock.fill"), .character)
            }
        case .backspace:
            return (.symbol("delete.left"), .modifier)
        case .space:
            return (.text("space", size: 16), .character)
        case .return:
            return (.text(model.returnKeyTitle, size: 16), model.returnKeyIsProminent ? .prominent : .modifier)
        case .page(.letters):
            return (.text("ABC", size: 16), .modifier)
        case .page(.numbers):
            return (.text("123", size: 16), .modifier)
        case .page(.symbols):
            return (.text("#+=", size: 16), .modifier)
        case .globe:
            return (.symbol("globe"), .modifier)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        keyFrames = KeyboardGeometry.frames(for: model.rows, in: bounds.size, keySpacing: Self.keySpacing)
        for (frame, view) in zip(keyFrames, keyViews) {
            view.frame = frame.visualFrame
        }
        if let globe = keyFrames.first(where: { $0.key == .globe }) {
            globeButton.frame = globe.touchFrame
            globeButton.isHidden = false
        } else {
            globeButton.isHidden = true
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
            let isBackspace = index.map { keys[$0] == .backspace } ?? false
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
            onKeyPress?(keys[index])
        }
    }

    private func cancelTrackedTouches() {
        for touch in Array(trackedTouches.keys) {
            release(touch, fires: false)
        }
    }

    private func keyIndex(at point: CGPoint) -> Int? {
        KeyboardGeometry.keyIndex(at: point, in: keyFrames, characterWeights: model.characterWeights)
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
