import CoreGraphics

public struct KeyFrame: Equatable, Sendable {
    public var key: Key
    public var touchFrame: CGRect
    public var visualFrame: CGRect
}

public struct KeyboardEdgeInsets: Equatable, Sendable {
    public var top: CGFloat
    public var left: CGFloat
    public var bottom: CGFloat
    public var right: CGFloat

    public static let zero = KeyboardEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)

    public init(top: CGFloat, left: CGFloat, bottom: CGFloat, right: CGFloat) {
        self.top = top
        self.left = left
        self.bottom = bottom
        self.right = right
    }

    public init(horizontal: CGFloat, vertical: CGFloat) {
        self.init(top: vertical, left: horizontal, bottom: vertical, right: horizontal)
    }
}

public struct OneHandedLayout: Equatable, Sendable {
    public var supportsAlignment: Bool
    public var activeAlignment: KeyboardAlignment
    public var contentMinX: CGFloat
    public var contentWidth: CGFloat
    public var gutterMinX: CGFloat?
    public var gutterWidth: CGFloat?

    public init(
        supportsAlignment: Bool,
        activeAlignment: KeyboardAlignment,
        contentMinX: CGFloat,
        contentWidth: CGFloat,
        gutterMinX: CGFloat? = nil,
        gutterWidth: CGFloat? = nil
    ) {
        self.supportsAlignment = supportsAlignment
        self.activeAlignment = activeAlignment
        self.contentMinX = contentMinX
        self.contentWidth = contentWidth
        self.gutterMinX = gutterMinX
        self.gutterWidth = gutterWidth
    }
}

public enum KeyboardGeometry {
    /// Width threshold above which the keyboard can dock to one side (unfolded foldables, iPads, landscape).
    public static let minimumWideWidth: CGFloat = 500
    /// Fallback docked width matching a folded cover screen before a folded width has been observed.
    public static let defaultOneHandedWidth: CGFloat = 450
    public static let minimumOneHandedWidth: CGFloat = 300
    public static let minimumGutterWidth: CGFloat = 72

    public static func oneHandedLayout(
        alignment: KeyboardAlignment,
        inWidth containerWidth: CGFloat,
        foldedWidth: CGFloat? = nil
    ) -> OneHandedLayout {
        let width = max(0, containerWidth)
        guard width >= minimumWideWidth else {
            return OneHandedLayout(
                supportsAlignment: false,
                activeAlignment: .full,
                contentMinX: 0,
                contentWidth: width
            )
        }
        guard alignment != .full else {
            return OneHandedLayout(
                supportsAlignment: true,
                activeAlignment: .full,
                contentMinX: 0,
                contentWidth: width
            )
        }
        let targetWidth = foldedWidth.map { min(max($0, minimumOneHandedWidth), minimumWideWidth) }
            ?? defaultOneHandedWidth
        let maxContentWidth = max(minimumOneHandedWidth, width - minimumGutterWidth)
        let contentWidth = min(targetWidth, maxContentWidth)
        let gutterWidth = width - contentWidth
        switch alignment {
        case .left:
            return OneHandedLayout(
                supportsAlignment: true,
                activeAlignment: .left,
                contentMinX: 0,
                contentWidth: contentWidth,
                gutterMinX: contentWidth,
                gutterWidth: gutterWidth
            )
        case .right:
            return OneHandedLayout(
                supportsAlignment: true,
                activeAlignment: .right,
                contentMinX: gutterWidth,
                contentWidth: contentWidth,
                gutterMinX: 0,
                gutterWidth: gutterWidth
            )
        case .full:
            return OneHandedLayout(
                supportsAlignment: true,
                activeAlignment: .full,
                contentMinX: 0,
                contentWidth: width
            )
        }
    }
    /// Returns frames in layout order, in points.
    /// `keySpacing` is the gap between adjacent keys; `edgeInsets` is the outer margin around the grid.
    public static func frames(
        for layout: KeyboardLayout,
        in size: CGSize,
        keySpacing: CGSize,
        edgeInsets: KeyboardEdgeInsets
    ) -> [KeyFrame] {
        guard let metrics = GridMetrics(layout: layout, size: size, keySpacing: keySpacing, edgeInsets: edgeInsets) else {
            return []
        }
        return layout.keys.map { placement in
            KeyFrame(
                key: placement.key,
                touchFrame: metrics.touchRect(for: placement.touchFrame),
                visualFrame: metrics.visualRect(for: placement.frame)
            )
        }
    }

    public static func frames(
        for layout: KeyboardLayout,
        in size: CGSize,
        keySpacing: CGSize,
        edgeInsets: CGSize = .zero
    ) -> [KeyFrame] {
        frames(
            for: layout,
            in: size,
            keySpacing: keySpacing,
            edgeInsets: KeyboardEdgeInsets(horizontal: edgeInsets.width, vertical: edgeInsets.height)
        )
    }

    public static func alternativesFrame(
        for layout: KeyboardLayout,
        in size: CGSize,
        keySpacing: CGSize,
        edgeInsets: KeyboardEdgeInsets
    ) -> CGRect? {
        guard let frame = layout.alternativesFrame,
              let metrics = GridMetrics(layout: layout, size: size, keySpacing: keySpacing, edgeInsets: edgeInsets)
        else { return nil }
        return metrics.visualRect(for: frame)
    }

    public static func alternativesFrame(
        for layout: KeyboardLayout,
        in size: CGSize,
        keySpacing: CGSize,
        edgeInsets: CGSize = .zero
    ) -> CGRect? {
        alternativesFrame(
            for: layout,
            in: size,
            keySpacing: keySpacing,
            edgeInsets: KeyboardEdgeInsets(horizontal: edgeInsets.width, vertical: edgeInsets.height)
        )
    }

    public static func symbolGridFrame(
        for layout: KeyboardLayout,
        in size: CGSize,
        keySpacing: CGSize,
        edgeInsets: KeyboardEdgeInsets
    ) -> CGRect? {
        guard let frame = layout.symbolGrid?.frame,
              let metrics = GridMetrics(layout: layout, size: size, keySpacing: keySpacing, edgeInsets: edgeInsets)
        else { return nil }
        return metrics.visualRect(for: frame)
    }

    public static func symbolGridFrame(
        for layout: KeyboardLayout,
        in size: CGSize,
        keySpacing: CGSize,
        edgeInsets: CGSize = .zero
    ) -> CGRect? {
        symbolGridFrame(
            for: layout,
            in: size,
            keySpacing: keySpacing,
            edgeInsets: KeyboardEdgeInsets(horizontal: edgeInsets.width, vertical: edgeInsets.height)
        )
    }

    /// Converts a point in layout view coordinates (points) into layout key-grid units.
    /// The visual center of a key placement maps exactly to `(placement.frame.midX, placement.frame.midY)`.
    public static func touchPoint(
        at point: CGPoint,
        for layout: KeyboardLayout,
        in size: CGSize,
        keySpacing: CGSize,
        edgeInsets: KeyboardEdgeInsets
    ) -> TouchPoint? {
        guard let metrics = GridMetrics(layout: layout, size: size, keySpacing: keySpacing, edgeInsets: edgeInsets) else {
            return nil
        }
        return metrics.touchPoint(at: point)
    }

    public static func touchPoint(
        at point: CGPoint,
        for layout: KeyboardLayout,
        in size: CGSize,
        keySpacing: CGSize,
        edgeInsets: CGSize = .zero
    ) -> TouchPoint? {
        touchPoint(
            at: point,
            for: layout,
            in: size,
            keySpacing: keySpacing,
            edgeInsets: KeyboardEdgeInsets(horizontal: edgeInsets.width, vertical: edgeInsets.height)
        )
    }

    private struct GridMetrics {
        let size: CGSize
        let columns: CGFloat
        let rows: CGFloat
        let keySpacing: CGSize
        let edgeInsets: KeyboardEdgeInsets
        let unitWidth: CGFloat
        let unitHeight: CGFloat

        init?(layout: KeyboardLayout, size: CGSize, keySpacing: CGSize, edgeInsets: KeyboardEdgeInsets) {
            guard layout.columns > 0, layout.rows > 0, size.width > 0, size.height > 0 else { return nil }
            self.size = size
            self.columns = CGFloat(layout.columns)
            self.rows = CGFloat(layout.rows)
            self.keySpacing = keySpacing
            self.edgeInsets = edgeInsets
            self.unitWidth = (size.width - edgeInsets.left - edgeInsets.right + keySpacing.width) / self.columns
            self.unitHeight = (size.height - edgeInsets.top - edgeInsets.bottom + keySpacing.height) / self.rows
        }

        func touchPoint(at point: CGPoint) -> TouchPoint? {
            guard unitWidth > 0, unitHeight > 0 else { return nil }
            let gridX = Double((point.x - edgeInsets.left + keySpacing.width / 2) / unitWidth)
            let gridY = Double((point.y - edgeInsets.top + keySpacing.height / 2) / unitHeight)
            let aspectRatio = Double(unitHeight / unitWidth)
            return TouchPoint(x: gridX, y: gridY, keyAspectRatio: aspectRatio)
        }

        func visualRect(for frame: CGRect) -> CGRect {
            CGRect(
                x: edgeInsets.left + frame.minX * unitWidth,
                y: edgeInsets.top + frame.minY * unitHeight,
                width: max(0, frame.width * unitWidth - keySpacing.width),
                height: max(0, frame.height * unitHeight - keySpacing.height)
            )
        }

        func touchRect(for frame: CGRect) -> CGRect {
            let minX = touchX(for: frame.minX)
            let maxX = touchX(for: frame.maxX)
            let minY = touchY(for: frame.minY)
            let maxY = touchY(for: frame.maxY)
            return CGRect(x: minX, y: minY, width: max(0, maxX - minX), height: max(0, maxY - minY))
        }

        private func touchX(for column: CGFloat) -> CGFloat {
            if column <= 0 { return 0 }
            if column >= columns { return size.width }
            return min(max(edgeInsets.left + column * unitWidth - keySpacing.width / 2, 0), size.width)
        }

        private func touchY(for row: CGFloat) -> CGFloat {
            if row <= 0 { return 0 }
            if row >= rows { return size.height }
            return min(max(edgeInsets.top + row * unitHeight - keySpacing.height / 2, 0), size.height)
        }
    }

    /// Weights in 0...1 bias character hits near edges (and gently expand Space into dead-end bottom-row edges
    /// when finishing a word). Key centers and modifier hits stay fixed.
    public static func keyIndex(
        at point: CGPoint,
        in frames: [KeyFrame],
        characterWeights: [Character: Double] = [:],
        spaceWeight: Double = 0
    ) -> Int? {
        guard let baseIndex = frames.firstIndex(where: { $0.touchFrame.contains(point) }) else { return nil }
        let clampedSpaceWeight = spaceWeight.isNaN ? 0 : min(max(spaceWeight, 0), 1)
        guard (!characterWeights.isEmpty || clampedSpaceWeight > 0), frames[baseIndex].key.isCharacter else {
            return baseIndex
        }

        // Outer touch frames include row margins. Use the narrowest character frame as one key unit.
        let keyUnitWidth = frames.lazy.filter(\.key.isCharacter).map(\.touchFrame.width).min() ?? 0
        let keyUnitHeight = frames[baseIndex].touchFrame.height
        guard keyUnitWidth > 0, keyUnitHeight > 0 else { return baseIndex }

        let logNormalizer = log1p(1 / weightSmoothing)
        var best = (index: baseIndex, score: CGFloat.infinity)
        for (index, frame) in frames.enumerated() {
            let clampedWeight: Double
            let maxExpansion: CGFloat
            switch frame.key.action {
            case .character(let text):
                let predictedWeight = text.count == 1 ? characterWeights[Character(text)] ?? 0 : 0
                clampedWeight = predictedWeight.isNaN ? 0 : min(max(predictedWeight, 0), 1)
                maxExpansion = maxExpansionInKeyUnits
            case .space where clampedSpaceWeight > 0:
                clampedWeight = clampedSpaceWeight
                maxExpansion = maxSpaceExpansionInKeyUnits
            default:
                continue
            }
            let touchFrame = frame.touchFrame
            let distanceInKeyUnits = hypot(
                max(touchFrame.minX - point.x, 0, point.x - touchFrame.maxX) / keyUnitWidth,
                max(touchFrame.minY - point.y, 0, point.y - touchFrame.maxY) / keyUnitHeight
            )
            // Log-odds expansion gives multi-way likely continuations (e.g. 't', 's', 'n' after "i")
            // strong invisible reach into unlikely neighbors ('y', 'w', 'h') while keeping visual centers fixed.
            let expansion = clampedWeight > 0
                ? maxExpansion * CGFloat(log1p(clampedWeight / weightSmoothing) / logNormalizer)
                : 0
            let score = distanceInKeyUnits - expansion
            if score < best.score || (score == best.score && index == baseIndex) {
                best = (index, score)
            }
        }
        return best.index
    }

    // Keep expansion well below half a key (0.5u) to protect every key's visual center.
    private static let maxExpansionInKeyUnits: CGFloat = 0.34
    private static let maxSpaceExpansionInKeyUnits: CGFloat = 0.22
    private static let weightSmoothing: Double = 0.015
}

private extension Key {
    var isCharacter: Bool {
        if case .character = action { true } else { false }
    }
}
