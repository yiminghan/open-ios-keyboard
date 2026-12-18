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

    var isCompactHeight = false {
        didSet {
            guard isCompactHeight != oldValue else { return }
            updateKeys()
            setNeedsLayout()
        }
    }

    /// When non-nil, renders the keyboard deck and keycaps as a physical mechanical keyboard.
    var mechanicalTheme: MechanicalKeyboardTheme? {
        didSet {
            guard mechanicalTheme != oldValue else { return }
            overrideUserInterfaceStyle = mechanicalTheme.map { $0.isLightCase ? .light : .dark } ?? .unspecified
            updateCallout()
            updateKeys()
            setNeedsLayout()
        }
    }

    /// Extra horizontal margins added per side when the host container provides less than native side inset.
    var leftEdgeInset: CGFloat = 0 {
        didSet {
            guard abs(leftEdgeInset - oldValue) > 0.01 else { return }
            setNeedsLayout()
        }
    }

    var rightEdgeInset: CGFloat = 0 {
        didSet {
            guard abs(rightEdgeInset - oldValue) > 0.01 else { return }
            setNeedsLayout()
        }
    }

    /// Indicates whether each side sits against the outer curved keyboard bezel (false beside a one-handed gutter).
    var touchesLeftBezel = true
    var touchesRightBezel = true

    var hitTestCharacterWeights: [Character: Double] = [:]
    var hitTestSpaceWeight: Double = 0

    var onKeyPress: ((KeyAction, TouchPoint?) -> Void)?

    /// Reports physical key travel for sound feedback, separately from the action a key fires.
    var onKeyStroke: ((KeySoundStroke, KeyAction) -> Void)?

    var alternatives: [Candidate] {
        get { alternativesView.alternatives }
        set { alternativesView.alternatives = newValue }
    }

    var onSelectAlternative: ((Candidate) -> Void)? {
        get { alternativesView.onSelect }
        set { alternativesView.onSelect = newValue }
    }

    /// Evaluated when the globe key is held. An empty list keeps the menu closed.
    var globeMenuItems: (() -> [KeyMenuItem])?

    private struct TrackedTouch {
        var keyIndex: Int?
        var firesOnRelease: Bool
        var lastPoint: CGPoint
    }

    private static let regularKeySpacing = CGSize(width: 6, height: 11)
    private static let compactKeySpacing = CGSize(width: 6, height: 7)
    private static let wideKeySpacing = CGSize(width: 10, height: 13)
    private static let mechanicalRegularKeySpacing = CGSize(width: 3.5, height: 3.5)
    private static let mechanicalWideKeySpacing = CGSize(width: 5.5, height: 5.5)
    private static let gridCornerRadius: CGFloat = 14
    private static let repeatDelay: TimeInterval = 0.5
    private static let repeatInterval: TimeInterval = 0.1
    private static let menuHoldDelay: TimeInterval = 0.35
    private static let menuMargin: CGFloat = 6

    private let mechanicalAccentBarView = MachinedSurfaceView()
    private let mechanicalPlateView = MachinedSurfaceView()
    private let contentView = ContainerView()
    private let calloutView = KeyCalloutView()
    private let gridLeftColumnDivider = UIView()
    private let gridRightColumnDivider = UIView()
    private var keys: [Key] = []
    private var keyViews: [KeyView] = []
    private var keyFrames: [KeyFrame] = []
    private let alternativesView = AlternativesListView()
    private let symbolGridView = SymbolGridView()
    private var trackedTouches: [UITouch: TrackedTouch] = [:]
    private var activeCalloutTouch: UITouch?
    private var calloutDismissWorkItem: DispatchWorkItem?
    private lazy var backspaceRepeat = KeyRepeatController<ObjectIdentifier> { onTick in
        let timer = Timer(
            fire: Date(timeIntervalSinceNow: Self.repeatDelay),
            interval: Self.repeatInterval,
            repeats: true
        ) { timer in
            let shouldContinue = MainActor.assumeIsolated {
                onTick()
            }
            if !shouldContinue {
                timer.invalidate()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        return {
            timer.invalidate()
        }
    }
    private let menuView = KeyMenuView()
    private var menuHoldTouch: UITouch?
    private var menuHoldWorkItem: DispatchWorkItem?
    /// The touch choosing from the open menu.
    private var menuTouch: UITouch?
    private var menuKeyIndex: Int?
    /// Releasing the hold without choosing leaves the menu open for a tap.
    private var menuStaysOpenOnRelease = false
    private var lastIsWideLayout = false

    private var isWideLayout: Bool {
        !isCompactHeight && bounds.width >= KeyboardGeometry.minimumWideWidth
    }

    var topEdgeInset: CGFloat {
        if layout.style == .grid {
            if isCompactHeight { return 2.5 }
            return isWideLayout ? 4 : 3
        }
        if isCompactHeight { return 3.5 }
        return isWideLayout ? 6.5 : 5.5
    }

    private var usesFlatGrid: Bool { layout.style == .grid && mechanicalTheme == nil }

    private var keySpacing: CGSize {
        guard !usesFlatGrid else { return .zero }
        if mechanicalTheme != nil {
            return isWideLayout ? Self.mechanicalWideKeySpacing : Self.mechanicalRegularKeySpacing
        }
        if isCompactHeight { return Self.compactKeySpacing }
        return isWideLayout ? Self.wideKeySpacing : Self.regularKeySpacing
    }

    private var keyEdgeInsets: KeyboardEdgeInsets {
        guard !usesFlatGrid else { return .zero }
        if let theme = mechanicalTheme {
            let sideMargin = max(3, min(leftEdgeInset, rightEdgeInset))
            let leftInset = max(sideMargin, leftEdgeInset)
            let rightInset = max(sideMargin, rightEdgeInset)
            let hasAccentBar = theme.accentBarColor != nil
            let plateTop: CGFloat = hasAccentBar ? 7.5 : 3.5
            let plateBottom: CGFloat = 3.5
            return KeyboardEdgeInsets(
                top: plateTop + 2.5,
                left: leftInset + 2.5,
                bottom: plateBottom + 2.5,
                right: rightInset + 2.5
            )
        }
        return KeyboardEdgeInsets(top: topEdgeInset, left: leftEdgeInset, bottom: 0, right: rightEdgeInset)
    }

    private var keycapCornerRadius: CGFloat {
        if isCompactHeight { return 7 }
        return isWideLayout ? 12 : 8
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        clipsToBounds = false
        backgroundColor = .hitTestClear
        alternativesView.isHidden = true
        symbolGridView.isHidden = true
        calloutView.isHidden = true
        menuView.isHidden = true
        symbolGridView.onSelect = { [weak self] symbol in
            self?.onKeyPress?(.character(symbol), nil)
        }
        mechanicalAccentBarView.isUserInteractionEnabled = false
        mechanicalAccentBarView.layer.cornerRadius = 1.25
        mechanicalAccentBarView.isHidden = true
        mechanicalPlateView.isUserInteractionEnabled = false
        mechanicalPlateView.layer.cornerRadius = 9
        mechanicalPlateView.layer.cornerCurve = .continuous
        mechanicalPlateView.isHidden = true
        addSubview(mechanicalAccentBarView)
        addSubview(mechanicalPlateView)
        addSubview(contentView)
        contentView.addSubview(alternativesView)
        contentView.addSubview(symbolGridView)
        for divider in [gridLeftColumnDivider, gridRightColumnDivider] {
            divider.backgroundColor = .gridHairline
            divider.isUserInteractionEnabled = false
            divider.isHidden = true
            contentView.addSubview(divider)
        }
        addSubview(calloutView)
        addSubview(menuView)
        registerForTraitChanges([UITraitDisplayScale.self, UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.updateContainerAppearance()
            self.setNeedsLayout()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isHidden: Bool {
        didSet {
            if isHidden {
                cancelTrackedTouches()
            }
        }
    }

    override func willMove(toWindow newWindow: UIWindow?) {
        super.willMove(toWindow: newWindow)
        if newWindow == nil {
            cancelTrackedTouches()
        }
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
        let appearance: KeyView.Appearance = usesFlatGrid ? .grid : .keycap
        let cornerRadius = keycapCornerRadius
        let wide = isWideLayout
        alternativesView.appearance = isGrid ? .grid : .keycap
        alternativesView.keycapStyle = mechanicalTheme.map {
            GridKeycapStyle(palette: $0.modifierKey, spacing: keySpacing, compact: isCompactHeight)
        }
        symbolGridView.keycapStyle = mechanicalTheme.map {
            GridKeycapStyle(palette: $0.alphaKey, spacing: keySpacing, compact: isCompactHeight)
        }
        updateContainerAppearance()
        for (placement, view) in zip(layout.keys, keyViews) {
            let key = placement.key
            view.appearance = appearance
            view.keycapCornerRadius = cornerRadius
            // Column 1 and 4 boundaries are drawn as uniform full-height overlays so modifier/pad fills stay symmetrical.
            let isRailBoundary = isGrid && (placement.frame.minX == 1 || placement.frame.minX == layout.columns - 1)
            view.showsLeadingDivider = isGrid && placement.frame.minX > 0 && !isRailBoundary
            view.showsTopDivider = isGrid && placement.frame.minY > 0

            let spec = Self.renderedSpec(
                for: placement,
                isGrid: isGrid,
                isCompactHeight: isCompactHeight,
                isWideLayout: wide
            )
            view.content = spec.content
            view.labelOffsetX = spec.labelOffsetX
            view.labelOffsetY = spec.labelOffsetY
            view.symbolOffsetY = spec.symbolOffsetY
            view.centersByGlyphBounds = spec.centersByGlyphBounds
            view.highlightedSymbolName = if case .backspace = key.action, case .symbol("delete.left") = key.label {
                "delete.left.fill"
            } else {
                nil
            }
            if key.action == .space && !isGrid {
                view.secondaryText = nil
                view.cornerTag = key.secondaryLabel
            } else {
                view.secondaryText = key.secondaryLabel
                view.cornerTag = nil
            }
            view.style = switch key.style {
            case .character: .character
            case .modifier: .modifier
            case .active: .active
            case .prominent: .prominent
            }
            view.accessibilityCustomActions = key.action == .globe
                ? globeMenuItems?().map { item in
                    UIAccessibilityCustomAction(name: item.title) { _ in
                        item.action()
                        return true
                    }
                }
                : nil
            view.accessibilityLabel = key.accessibilityLabel ?? Self.accessibilityLabel(for: key)
            let isSelectedShift: Bool = if case .shift = key.action, case .symbol(let name) = key.label {
                name == "shift.fill" || name == "capslock.fill"
            } else {
                false
            }
            view.isCompactHeight = isCompactHeight
            view.mechanicalPalette = mechanicalTheme.map { theme in
                if key.action == .return || key.style == .prominent || isSelectedShift || key.style == .active {
                    return theme.accentKey
                }
                if key.action == .space {
                    return theme.spaceKey
                }
                if key.style == .modifier {
                    return theme.modifierKey
                }
                return theme.alphaKey
            }
            if case .character(let text) = key.action {
                view.showsHomingBar = text == "f" || text == "F" || text == "j" || text == "J"
            } else {
                view.showsHomingBar = false
            }
            view.isSelectedAccessibility = isSelectedShift || key.style == .active
            let action = key.action
            view.onAccessibilityActivate = { [weak self] in
                self?.onKeyPress?(action, nil)
            }
        }
    }

    private struct RenderedSpec {
        var content: KeyView.Content
        var labelOffsetX: CGFloat = 0
        var labelOffsetY: CGFloat = 0
        var symbolOffsetY: CGFloat = 0
        var centersByGlyphBounds = false
    }

    private static let caseSensitivePunctuation: Set<String> = ["-", "(", ")", "@", "[", "]", "{", "}"]
    private static let baselinePunctuation: Set<String> = [".", ","]
    private static let colonPunctuation: Set<String> = [":"]
    private static let semicolonPunctuation: Set<String> = [";"]
    private static let displayQuotes: [String: String] = ["\"": "”", "'": "’"]
    private static let offCenterCJKPunctuation: Set<String> = ["、", "；", "：", "，", "。"]

    private static func renderedSpec(
        for placement: KeyPlacement,
        isGrid: Bool,
        isCompactHeight: Bool,
        isWideLayout: Bool
    ) -> RenderedSpec {
        let key = placement.key
        switch key.label {
        case .symbol(let name):
            let pointSize: CGFloat = isCompactHeight ? 17 : (isWideLayout ? 21 : 19)
            let offsetY: CGFloat = switch name {
            case "shift", "shift.fill", "capslock.fill": 0.33
            case "delete.left", "delete.left.fill": 0.5
            case "return.left": -0.5
            default: 0
            }
            return RenderedSpec(
                content: .symbol(name, pointSize: pointSize, weight: .regular),
                symbolOffsetY: offsetY
            )
        case .text(let text):
            if isGrid {
                let size: CGFloat = switch key.labelSize {
                case .large: 25
                case .medium: 22
                case .small: 16
                }
                let centersGlyph = text.count == 1 && offCenterCJKPunctuation.contains(text)
                return RenderedSpec(
                    content: .text(text, size: size, weight: .regular),
                    centersByGlyphBounds: centersGlyph
                )
            }
            if key.action == .space {
                return RenderedSpec(content: .text(text, size: 15, weight: .regular))
            }
            switch key.labelSize {
            case .large:
                let isLowercaseLetter = text.count == 1 && (text.first?.isLowercase ?? false)
                if isLowercaseLetter {
                    let size: CGFloat = isCompactHeight ? 22 : (isWideLayout ? 27 : 25)
                    let offset: CGFloat = isCompactHeight ? -1.5 : (isWideLayout ? -2.5 : -2.33)
                    let offsetX: CGFloat = text == "q" ? 0.75 : 0
                    return RenderedSpec(
                        content: .text(text, size: size, weight: .regular),
                        labelOffsetX: offsetX,
                        labelOffsetY: offset
                    )
                }
                return Self.renderedNonLowercaseCharacter(
                    text: text,
                    isCompactHeight: isCompactHeight,
                    isWideLayout: isWideLayout
                )
            case .medium:
                return Self.renderedNonLowercaseCharacter(
                    text: text,
                    isCompactHeight: isCompactHeight,
                    isWideLayout: isWideLayout
                )
            case .small:
                if case .page(let target) = key.action {
                    if target == .symbols {
                        let size: CGFloat = isCompactHeight ? 12.5 : 13.5
                        return RenderedSpec(content: .text(text, size: size, weight: .regular), labelOffsetY: -0.5)
                    }
                    let width = placement.frame.width
                    let size: CGFloat
                    if width <= 1.05 {
                        size = isCompactHeight ? 13 : 14
                    } else if width <= 1.35 {
                        if target == .letters {
                            size = isCompactHeight ? 14.5 : 16
                        } else {
                            size = isCompactHeight ? 16 : 18
                        }
                    } else {
                        size = isCompactHeight ? 16 : 18
                    }
                    let offset: CGFloat = width <= 1.05 ? -0.5 : -0.67
                    return RenderedSpec(content: .text(text, size: size, weight: .regular), labelOffsetY: offset)
                }
                let size: CGFloat = isCompactHeight ? 15 : 16
                return RenderedSpec(content: .text(text, size: size, weight: .regular))
            }
        }
    }

    private static func renderedNonLowercaseCharacter(
        text: String,
        isCompactHeight: Bool,
        isWideLayout: Bool
    ) -> RenderedSpec {
        if baselinePunctuation.contains(text) {
            let size: CGFloat = isCompactHeight ? 22 : 26
            return RenderedSpec(content: .text(text, size: size, weight: .regular), labelOffsetY: 0)
        }
        if colonPunctuation.contains(text) {
            let size: CGFloat = isCompactHeight ? 21 : 25
            return RenderedSpec(content: .text(text, size: size, weight: .regular), labelOffsetY: -1.0)
        }
        if semicolonPunctuation.contains(text) {
            let size: CGFloat = isCompactHeight ? 20 : 23
            return RenderedSpec(content: .text(text, size: size, weight: .regular), labelOffsetY: -1.0)
        }
        if caseSensitivePunctuation.contains(text) {
            let size: CGFloat = isCompactHeight ? 20 : (isWideLayout ? 25 : 22)
            let offset: CGFloat = isCompactHeight ? -0.5 : -1.33
            return RenderedSpec(
                content: .text(text, size: size, weight: .regular, caseSensitiveLayout: true),
                labelOffsetY: offset
            )
        }
        if let displayQuote = displayQuotes[text] {
            let size: CGFloat = isCompactHeight ? 21 : 23
            return RenderedSpec(content: .text(displayQuote, size: size, weight: .regular), labelOffsetY: -1.0)
        }
        let size: CGFloat = isCompactHeight ? 20 : (isWideLayout ? 25 : 22)
        let offset: CGFloat = isCompactHeight ? -0.5 : (isWideLayout ? -1.5 : -1.33)
        return RenderedSpec(content: .text(text, size: size, weight: .regular), labelOffsetY: offset)
    }

    private static func accessibilityLabel(for key: Key) -> String? {
        switch key.action {
        case .character(let text):
            if case .text(let label) = key.label, !label.isEmpty { return label }
            return text
        case .shift:
            if case .symbol("capslock.fill") = key.label { return "Caps Lock" }
            return "Shift"
        case .backspace:
            return "Delete"
        case .space:
            return "Space"
        case .return:
            if case .text(let label) = key.label, !label.isEmpty { return label }
            return "Return"
        case .page(.numbers):
            return "Numbers"
        case .page(.symbols):
            return "Symbols"
        case .page(.letters):
            return "Letters"
        case .page(let page):
            return page.rawValue
        case .globe:
            return "Next keyboard"
        case .emoji:
            return "Emoji"
        case .custom(let id):
            if case .text(let label) = key.label, !label.isEmpty { return label }
            return id
        }
    }

    private func updateContainerAppearance() {
        let hairline = 1 / max(traitCollection.displayScale, 1)
        if let theme = mechanicalTheme {
            if let accentBarColor = theme.accentBarColor {
                mechanicalAccentBarView.isHidden = false
                mechanicalAccentBarView.shade([
                    accentBarColor.darkened(by: 0.26), accentBarColor.uiColor,
                    accentBarColor.lightened(by: 0.38), accentBarColor.uiColor,
                    accentBarColor.darkened(by: 0.16), accentBarColor.lightened(by: 0.22),
                    accentBarColor.darkened(by: 0.2),
                ], at: [0, 0.12, 0.23, 0.39, 0.66, 0.87, 1], horizontal: true)
                mechanicalAccentBarView.layer.borderWidth = hairline
                mechanicalAccentBarView.layer.borderColor = UIColor.black.withAlphaComponent(0.35).cgColor
            } else {
                mechanicalAccentBarView.isHidden = true
            }

            mechanicalPlateView.isHidden = false
            let plate = theme.plateColor
            mechanicalPlateView.shade([
                plate.darkened(by: 0.65), plate.darkened(by: 0.24), plate.uiColor,
                plate.uiColor, plate.lightened(by: 0.10),
            ], at: [0, 0.018, 0.10, 0.988, 1])
            mechanicalPlateView.layer.borderWidth = hairline
            mechanicalPlateView.layer.borderColor = UIColor.black.withAlphaComponent(0.42).cgColor
        } else {
            mechanicalAccentBarView.isHidden = true
            mechanicalPlateView.isHidden = true
        }

        if usesFlatGrid {
            contentView.clipsToBounds = true
            contentView.layer.cornerRadius = Self.gridCornerRadius
            contentView.layer.cornerCurve = .continuous
            contentView.layer.borderWidth = hairline
            contentView.layer.borderColor = UIColor.gridHairline.resolvedColor(with: traitCollection).cgColor
        } else {
            contentView.clipsToBounds = false
            contentView.layer.cornerRadius = 0
            contentView.layer.borderWidth = 0
            contentView.layer.borderColor = nil
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let wide = isWideLayout
        if wide != lastIsWideLayout {
            lastIsWideLayout = wide
            updateKeys()
        }
        updateFrames()
    }

    private func updateFrames() {
        let isGrid = usesFlatGrid
        if isGrid {
            let gridRect = CGRect(
                x: leftEdgeInset,
                y: topEdgeInset,
                width: max(0, bounds.width - leftEdgeInset - rightEdgeInset),
                height: max(0, bounds.height - topEdgeInset)
            )
            contentView.frame = pixelSnapped(gridRect)
        } else {
            contentView.frame = bounds
            if let theme = mechanicalTheme {
                let sideMargin = max(3, min(leftEdgeInset, rightEdgeInset))
                let leftInset = max(sideMargin, leftEdgeInset)
                let rightInset = max(sideMargin, rightEdgeInset)
                let hasAccentBar = theme.accentBarColor != nil

                if hasAccentBar {
                    mechanicalAccentBarView.frame = pixelSnapped(CGRect(
                        x: leftInset + 2,
                        y: 1.5,
                        width: max(0, bounds.width - leftInset - rightInset - 4),
                        height: 2.5
                    ))
                }

                let plateTop: CGFloat = hasAccentBar ? 7.5 : 3.5
                let plateBottom: CGFloat = 3.5
                mechanicalPlateView.frame = pixelSnapped(CGRect(
                    x: leftInset,
                    y: plateTop,
                    width: max(0, bounds.width - leftInset - rightInset),
                    height: max(0, bounds.height - plateTop - plateBottom)
                ))
            }
        }

        let spacing = keySpacing
        let edgeInsets = keyEdgeInsets
        let layoutSize = contentView.bounds.size
        var keyLayout = layout
        if mechanicalTheme != nil, layout.style == .standard {
            for index in keyLayout.keys.indices {
                keyLayout.keys[index].frame = layout.keys[index].touchFrame
            }
        }
        keyFrames = KeyboardGeometry.frames(for: keyLayout, in: layoutSize, keySpacing: spacing, edgeInsets: edgeInsets)
        for (frame, view) in zip(keyFrames, keyViews) {
            view.frame = pixelSnapped(frame.visualFrame)
        }
        if let frame = KeyboardGeometry.alternativesFrame(
            for: layout,
            in: layoutSize,
            keySpacing: spacing,
            edgeInsets: edgeInsets
        ) {
            alternativesView.visibleRowCount = max(1, Int(layout.alternativesFrame?.height ?? 4))
            alternativesView.frame = pixelSnapped(frame.insetBy(dx: -spacing.width / 2, dy: -spacing.height / 2))
            alternativesView.isHidden = false
        } else {
            alternativesView.isHidden = true
        }
        if let symbolGrid = layout.symbolGrid,
           let frame = KeyboardGeometry.symbolGridFrame(
               for: layout,
               in: layoutSize,
               keySpacing: spacing,
               edgeInsets: edgeInsets
           ) {
            symbolGridView.columnCount = symbolGrid.columns
            symbolGridView.visibleRowCount = max(1, Int(symbolGrid.frame.height))
            symbolGridView.showsLeadingDivider = false
            symbolGridView.showsTopDivider = isGrid && symbolGrid.frame.minY > 0
            symbolGridView.symbols = symbolGrid.symbols
            symbolGridView.frame = pixelSnapped(frame.insetBy(dx: -spacing.width / 2, dy: -spacing.height / 2))
            symbolGridView.isHidden = false
        } else {
            symbolGridView.isHidden = true
        }
        if isGrid && layout.columns >= 3 && layoutSize.width > 0 && layoutSize.height > 0 {
            let scale = max(traitCollection.displayScale, 1)
            let hairline = 1 / scale
            let colWidth = layoutSize.width / CGFloat(layout.columns)
            // Place both column dividers symmetrically on the character pad side of each rail boundary.
            let leftX = (colWidth * scale).rounded() / scale
            let rightX = ((CGFloat(layout.columns - 1) * colWidth) * scale).rounded() / scale - hairline
            gridLeftColumnDivider.frame = CGRect(x: leftX, y: 0, width: hairline, height: layoutSize.height)
            gridRightColumnDivider.frame = CGRect(x: rightX, y: 0, width: hairline, height: layoutSize.height)
            gridLeftColumnDivider.isHidden = false
            gridRightColumnDivider.isHidden = false
            contentView.bringSubviewToFront(gridLeftColumnDivider)
            contentView.bringSubviewToFront(gridRightColumnDivider)
        } else {
            gridLeftColumnDivider.isHidden = true
            gridRightColumnDivider.isHidden = true
        }
        updateCallout()
        updateMenuFrame()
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
        calloutDismissWorkItem?.cancel()
        calloutDismissWorkItem = nil
        guard menuView.isHidden else {
            stopRepeatingBackspace()
            if menuTouch == nil, let touch = touches.first {
                menuTouch = touch
                menuStaysOpenOnRelease = false
                menuView.highlightedIndex = menuView.index(at: touch.location(in: menuView))
            }
            return
        }
        commitTrackedTouches()
        for touch in touches {
            let location = touch.location(in: self)
            let index = keyIndex(at: location)
            let isBackspace = index.map { keys[$0].action == .backspace } ?? false
            trackedTouches[touch] = TrackedTouch(keyIndex: index, firesOnRelease: !isBackspace, lastPoint: location)
            activeCalloutTouch = touch
            setHighlighted(true, at: index)
            if let index, !isBackspace {
                onKeyStroke?(.down, keys[index].action)
            }
            if index.map({ keys[$0].action == .globe }) ?? false {
                scheduleMenuHold(for: touch)
            }
            if isBackspace {
                startRepeatingBackspace(for: touch)
            } else {
                stopRepeatingBackspace()
            }
        }
        updateCallout()
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            if touch === menuTouch {
                let index = menuView.index(at: touch.location(in: menuView))
                if index != nil {
                    menuStaysOpenOnRelease = false
                }
                menuView.highlightedIndex = index
                continue
            }
            guard let tracked = trackedTouches[touch] else { continue }
            let location = touch.location(in: self)
            let index = keyIndex(at: location)
            guard index != tracked.keyIndex else {
                trackedTouches[touch]?.lastPoint = location
                continue
            }
            if touch === menuHoldTouch {
                cancelMenuHold()
            }
            if !tracked.firesOnRelease {
                stopRepeatingBackspace()
            } else {
                backspaceRepeat.cancel(for: ObjectIdentifier(touch))
            }
            setHighlighted(false, at: tracked.keyIndex)
            setHighlighted(true, at: index)
            trackedTouches[touch] = TrackedTouch(keyIndex: index, firesOnRelease: true, lastPoint: location)
            activeCalloutTouch = touch
        }
        updateCallout()
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        let hadVisibleCallout = !calloutView.isHidden
        for touch in touches {
            if touch === menuTouch {
                finishMenuTouch()
            } else {
                if trackedTouches[touch] != nil {
                    trackedTouches[touch]?.lastPoint = touch.location(in: self)
                }
                release(touch, fires: true)
            }
        }
        if hadVisibleCallout && activeCalloutTouch == nil {
            scheduleCalloutDismiss()
        } else {
            updateCallout()
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        calloutDismissWorkItem?.cancel()
        calloutDismissWorkItem = nil
        for touch in touches {
            if touch === menuTouch {
                dismissMenu()
            } else {
                release(touch, fires: false)
            }
        }
        updateCallout()
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        // An open menu takes every touch, including those above the keys.
        menuView.isHidden ? super.hitTest(point, with: event) : self
    }

    private func scheduleMenuHold(for touch: UITouch) {
        cancelMenuHold()
        let workItem = DispatchWorkItem { [weak self, weak touch] in
            guard let self, let touch, self.menuHoldTouch === touch else { return }
            self.openMenu(for: touch)
        }
        menuHoldTouch = touch
        menuHoldWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.menuHoldDelay, execute: workItem)
    }

    private func cancelMenuHold() {
        menuHoldWorkItem?.cancel()
        menuHoldWorkItem = nil
        menuHoldTouch = nil
    }

    private func openMenu(for touch: UITouch) {
        cancelMenuHold()
        stopRepeatingBackspace()
        guard let index = trackedTouches[touch]?.keyIndex,
              let items = globeMenuItems?(),
              !items.isEmpty
        else { return }
        // The key stays highlighted while its menu is open, and the hold no longer presses it.
        trackedTouches[touch] = nil
        for otherTouch in Array(trackedTouches.keys) {
            release(otherTouch, fires: false)
        }
        menuKeyIndex = index
        menuTouch = touch
        menuStaysOpenOnRelease = true
        menuView.items = items
        menuView.isHidden = false
        updateMenuFrame()
    }

    private func updateMenuFrame() {
        guard !menuView.isHidden, let menuKeyIndex, keyViews.indices.contains(menuKeyIndex) else { return }
        let keyRect = keyViews[menuKeyIndex].convert(keyViews[menuKeyIndex].bounds, to: self)
        let size = menuView.preferredSize(maxWidth: bounds.width - 2 * Self.menuMargin)
        let minX = min(max(keyRect.minX, Self.menuMargin), bounds.width - Self.menuMargin - size.width)
        // The menu may rise over the bar above the keys, but not past the keyboard’s top edge.
        let minY = max(keyRect.minY - Self.menuMargin - size.height, Self.menuMargin - frame.minY)
        menuView.frame = pixelSnapped(CGRect(origin: CGPoint(x: minX, y: minY), size: size))
    }

    private func finishMenuTouch() {
        menuTouch = nil
        if let index = menuView.highlightedIndex {
            let action = menuView.items[index].action
            dismissMenu()
            // Invoke last: may mutate layout and rebuild keys re-entrantly.
            action()
        } else if !menuStaysOpenOnRelease {
            dismissMenu()
        }
        menuStaysOpenOnRelease = false
    }

    func dismissMenu() {
        cancelMenuHold()
        guard !menuView.isHidden else { return }
        menuView.isHidden = true
        menuTouch = nil
        setHighlighted(false, at: menuKeyIndex)
        menuKeyIndex = nil
    }

    private func scheduleCalloutDismiss() {
        calloutDismissWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            guard let self, self.activeCalloutTouch == nil else { return }
            self.calloutView.isHidden = true
        }
        calloutDismissWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06, execute: workItem)
    }

    private func release(_ touch: UITouch, fires: Bool) {
        if activeCalloutTouch === touch {
            activeCalloutTouch = nil
        }
        if menuHoldTouch === touch {
            cancelMenuHold()
        }
        backspaceRepeat.cancel(for: ObjectIdentifier(touch))
        guard let tracked = trackedTouches.removeValue(forKey: touch) else { return }
        setHighlighted(false, at: tracked.keyIndex)
        if fires, let index = tracked.keyIndex {
            onKeyStroke?(.up, keys[index].action)
        }
        if !tracked.firesOnRelease {
            stopRepeatingBackspace()
        } else if fires, let index = tracked.keyIndex {
            let normalizedTouch = touchPoint(at: tracked.lastPoint)
            // Invoke last: may mutate layout and rebuild keys re-entrantly.
            onKeyPress?(keys[index].action, normalizedTouch)
        }
    }

    private func commitTrackedTouches() {
        for touch in Array(trackedTouches.keys) {
            release(touch, fires: true)
        }
    }

    func cancelTrackedTouches() {
        calloutDismissWorkItem?.cancel()
        calloutDismissWorkItem = nil
        stopRepeatingBackspace()
        for touch in Array(trackedTouches.keys) {
            release(touch, fires: false)
        }
        activeCalloutTouch = nil
        calloutView.isHidden = true
        dismissMenu()
    }

    private func updateCallout() {
        guard mechanicalTheme == nil, layout.style == .standard,
              let touch = activeCalloutTouch,
              let index = trackedTouches[touch]?.keyIndex,
              keyViews.indices.contains(index),
              case .character = keys[index].action,
              case .text(let text) = keys[index].label,
              !text.isEmpty
        else {
            calloutView.isHidden = true
            return
        }

        let keyRect = keyViews[index].convert(keyViews[index].bounds, to: self)
        let desiredHeadHeight: CGFloat = isCompactHeight ? 42 : 48
        let headWidth = max(keyRect.width * 1.48, 52)
        // Keep edge-key heads strictly flush with the key's outer edge (no outward 2pt kink).
        let minBoundX = max(leftEdgeInset, 0)
        let maxBoundX = max(minBoundX, bounds.width - max(rightEdgeInset, 0) - headWidth)
        let headMinX = min(max(keyRect.midX - headWidth / 2, minBoundX), maxBoundX)

        let isTopRow = keyRect.minY < 16
        let isLeftEdge = touchesLeftBezel && abs(headMinX - keyRect.minX) <= 0.5
        let isRightEdge = touchesRightBezel && abs(headMinX + headWidth - keyRect.maxX) <= 0.5
        let isTopCornerEdge = isTopRow && (isLeftEdge || isRightEdge)

        // Top-row corner keys sit under the curved Liquid Glass top bezel; keep clean clearance + matching outer curve.
        let topMargin: CGFloat = isTopCornerEdge ? (isCompactHeight ? 4 : 9) : 2
        let neckHeight: CGFloat = isTopCornerEdge ? (isCompactHeight ? 5 : 7) : (isCompactHeight ? 6 : 10)
        let minHeadroom: CGFloat = isCompactHeight ? 28 : 34
        let headroom = keyRect.minY + frame.minY - topMargin
        // If there isn't room above the key (e.g. top row with a hidden bar), rely on pressed-key highlight cleanly.
        guard headroom >= minHeadroom else {
            calloutView.isHidden = true
            return
        }
        let topReach = min(desiredHeadHeight + neckHeight, headroom)
        let headHeight = max(24, topReach - neckHeight)

        let totalMinX = min(headMinX, keyRect.minX)
        let totalMaxX = max(headMinX + headWidth, keyRect.maxX)
        let totalMinY = keyRect.minY - headHeight - neckHeight
        let snappedFrame = pixelSnapped(CGRect(
            x: totalMinX,
            y: totalMinY,
            width: totalMaxX - totalMinX,
            height: keyRect.maxY - totalMinY
        ))

        let localHead = CGRect(
            x: headMinX - snappedFrame.minX,
            y: totalMinY - snappedFrame.minY,
            width: headWidth,
            height: headHeight
        )
        let localStem = CGRect(
            x: keyRect.minX - snappedFrame.minX,
            y: keyRect.minY - snappedFrame.minY,
            width: keyRect.width,
            height: keyRect.height
        )
        calloutView.frame = snappedFrame
        calloutView.configure(
            text: Self.displayQuotes[text] ?? text,
            headRect: localHead,
            stemRect: localStem,
            stemCornerRadius: keycapCornerRadius,
            topLeftHeadRadius: isTopRow && isLeftEdge ? 18 : 11,
            topRightHeadRadius: isTopRow && isRightEdge ? 18 : 11,
            isTopRow: isTopRow,
            isCompactHeight: isCompactHeight
        )
        calloutView.isHidden = false
    }

    private func keyIndex(at point: CGPoint) -> Int? {
        guard contentView.bounds.width > 0, contentView.bounds.height > 0 else { return nil }
        let localX = min(max(point.x - contentView.frame.minX, 0), contentView.bounds.width - 0.001)
        let localY = point.y - contentView.frame.minY
        return KeyboardGeometry.keyIndex(
            at: CGPoint(x: localX, y: localY),
            in: keyFrames,
            characterWeights: hitTestCharacterWeights,
            spaceWeight: hitTestSpaceWeight
        )
    }

    private func touchPoint(at point: CGPoint) -> TouchPoint? {
        guard contentView.bounds.width > 0, contentView.bounds.height > 0 else { return nil }
        let localX = min(max(point.x - contentView.frame.minX, 0), contentView.bounds.width - 0.001)
        let localY = point.y - contentView.frame.minY
        return KeyboardGeometry.touchPoint(
            at: CGPoint(x: localX, y: localY),
            for: layout,
            in: contentView.bounds.size,
            keySpacing: keySpacing,
            edgeInsets: keyEdgeInsets
        )
    }

    private func setHighlighted(_ isHighlighted: Bool, at index: Int?) {
        guard let index, keyViews.indices.contains(index) else { return }
        keyViews[index].isHighlighted = isHighlighted
    }

    private var isVisibleInWindow: Bool {
        window != nil && sequence(first: self as UIView, next: \.superview).allSatisfy { !$0.isHidden }
    }

    private static func isActiveTouchPhase(_ phase: UITouch.Phase) -> Bool {
        switch phase {
        case .began, .moved, .stationary:
            true
        default:
            false
        }
    }

    private func startRepeatingBackspace(for touch: UITouch) {
        backspaceRepeat.begin(
            for: ObjectIdentifier(touch),
            canContinue: { [weak self, weak touch] in
                guard let self,
                      let touch,
                      self.isVisibleInWindow,
                      self.isUserInteractionEnabled,
                      Self.isActiveTouchPhase(touch.phase),
                      let tracked = self.trackedTouches[touch],
                      !tracked.firesOnRelease
                else { return false }
                return true
            },
            onStale: { [weak self, weak touch] _ in
                guard let self, let touch, !Self.isActiveTouchPhase(touch.phase) else { return }
                self.release(touch, fires: false)
            },
            onTrigger: { [weak self] in
                self?.onKeyStroke?(.down, .backspace)
                self?.onKeyPress?(.backspace, nil)
            }
        )
    }

    private func stopRepeatingBackspace() {
        backspaceRepeat.cancel()
    }
}

private final class KeyCalloutView: UIView {
    private let shapeLayer = CAShapeLayer()
    private let label = UILabel()
    private var headRect: CGRect = .zero
    private var stemRect: CGRect = .zero
    private var stemCornerRadius: CGFloat = 8
    private var topLeftHeadRadius: CGFloat = 11
    private var topRightHeadRadius: CGFloat = 11
    private var labelOffsetY: CGFloat = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear

        shapeLayer.shadowColor = UIColor.black.cgColor
        shapeLayer.shadowRadius = 7
        shapeLayer.shadowOffset = CGSize(width: 0, height: 2)
        layer.addSublayer(shapeLayer)

        label.textAlignment = .center
        label.textColor = .label
        addSubview(label)

        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitDisplayScale.self]) { (self: Self, _) in
            self.updateColors()
        }
        updateColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(
        text: String,
        headRect: CGRect,
        stemRect: CGRect,
        stemCornerRadius: CGFloat,
        topLeftHeadRadius: CGFloat = 11,
        topRightHeadRadius: CGFloat = 11,
        isTopRow: Bool = false,
        isCompactHeight: Bool
    ) {
        self.headRect = headRect
        self.stemRect = stemRect
        self.stemCornerRadius = stemCornerRadius
        self.topLeftHeadRadius = topLeftHeadRadius
        self.topRightHeadRadius = topRightHeadRadius
        label.text = text
        let isLowercase = text.count == 1 && (text.first?.isLowercase ?? false)
        // Keep one uniform glyph size across the entire top row so sliding q <-> w never jumps font size.
        let fontSize: CGFloat = if isCompactHeight {
            26
        } else if isTopRow {
            30
        } else {
            34
        }
        label.font = .systemFont(ofSize: fontSize, weight: .regular)
        labelOffsetY = isLowercase ? -2.0 : -0.5
        updateGeometry()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        updateGeometry()
    }

    private func updateGeometry() {
        let path = Self.calloutPath(
            head: headRect,
            stem: stemRect,
            stemRadius: stemCornerRadius,
            topLeftRadius: topLeftHeadRadius,
            topRightRadius: topRightHeadRadius
        )
        shapeLayer.frame = bounds
        shapeLayer.path = path.cgPath
        shapeLayer.shadowPath = path.cgPath
        label.frame = headRect.offsetBy(dx: 0, dy: labelOffsetY)
    }

    /// Continuous rounded-head + flared-neck + keycap-stem path anchored to the pressed key.
    private static func calloutPath(
        head: CGRect,
        stem: CGRect,
        stemRadius: CGFloat,
        topLeftRadius: CGFloat,
        topRightRadius: CGFloat
    ) -> UIBezierPath {
        let rTL = min(topLeftRadius, head.width / 2, head.height / 2)
        let rTR = min(topRightRadius, head.width / 2, head.height / 2)
        let rStem = min(stemRadius, stem.width / 2, stem.height / 2)
        let neckTop = head.maxY
        let neckBottom = stem.minY + 4
        let neckMid = (neckTop + neckBottom) / 2

        let path = UIBezierPath()
        // Top-left corner of head, clockwise.
        path.move(to: CGPoint(x: head.minX + rTL, y: head.minY))
        path.addLine(to: CGPoint(x: head.maxX - rTR, y: head.minY))
        path.addQuadCurve(
            to: CGPoint(x: head.maxX, y: head.minY + rTR),
            controlPoint: CGPoint(x: head.maxX, y: head.minY)
        )
        path.addLine(to: CGPoint(x: head.maxX, y: neckTop - 2))
        // Right flared neck down to stem right edge.
        path.addCurve(
            to: CGPoint(x: stem.maxX, y: neckBottom),
            controlPoint1: CGPoint(x: head.maxX, y: neckMid),
            controlPoint2: CGPoint(x: stem.maxX, y: neckMid)
        )
        // Right edge and bottom of stem.
        path.addLine(to: CGPoint(x: stem.maxX, y: stem.maxY - rStem))
        path.addQuadCurve(
            to: CGPoint(x: stem.maxX - rStem, y: stem.maxY),
            controlPoint: CGPoint(x: stem.maxX, y: stem.maxY)
        )
        path.addLine(to: CGPoint(x: stem.minX + rStem, y: stem.maxY))
        path.addQuadCurve(
            to: CGPoint(x: stem.minX, y: stem.maxY - rStem),
            controlPoint: CGPoint(x: stem.minX, y: stem.maxY)
        )
        path.addLine(to: CGPoint(x: stem.minX, y: neckBottom))
        // Left flared neck back up to head left edge.
        path.addCurve(
            to: CGPoint(x: head.minX, y: neckTop - 2),
            controlPoint1: CGPoint(x: stem.minX, y: neckMid),
            controlPoint2: CGPoint(x: head.minX, y: neckMid)
        )
        path.addLine(to: CGPoint(x: head.minX, y: head.minY + rTL))
        path.addQuadCurve(
            to: CGPoint(x: head.minX + rTL, y: head.minY),
            controlPoint: CGPoint(x: head.minX, y: head.minY)
        )
        path.close()
        return path
    }

    private func updateColors() {
        shapeLayer.fillColor = UIColor.keycapCalloutFill.resolvedColor(with: traitCollection).cgColor
        shapeLayer.strokeColor = UIColor.keycapCalloutStroke.resolvedColor(with: traitCollection).cgColor
        shapeLayer.lineWidth = 1 / max(traitCollection.displayScale, 1)
        shapeLayer.shadowOpacity = traitCollection.userInterfaceStyle == .dark ? 0.30 : 0.16
        label.textColor = .label
    }
}

private final class ContainerView: UIView {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        return hit === self ? nil : hit
    }
}
