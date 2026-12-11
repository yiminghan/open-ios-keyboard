import CoreText
import UIKit

final class KeyView: UIView {
    enum Style {
        case character
        case modifier
        case active
        case prominent
    }

    enum Appearance {
        case keycap
        case grid
    }

    enum Content: Equatable {
        case text(String, size: CGFloat, weight: UIFont.Weight = .regular, caseSensitiveLayout: Bool = false)
        case symbol(String, pointSize: CGFloat, weight: UIImage.SymbolWeight = .regular)
    }

    var appearance: Appearance = .keycap {
        didSet {
            guard appearance != oldValue else { return }
            updateAppearance()
        }
    }

    var keycapCornerRadius: CGFloat = 8 {
        didSet {
            guard keycapCornerRadius != oldValue else { return }
            updateAppearance()
        }
    }

    var style: Style = .character {
        didSet {
            updateColors()
            updateContent()
            setNeedsLayout()
        }
    }

    var content: Content = .text("", size: 0) {
        didSet {
            guard content != oldValue else { return }
            updateContent()
        }
    }

    var highlightedSymbolName: String? {
        didSet {
            guard highlightedSymbolName != oldValue else { return }
            updateContent()
        }
    }

    var labelOffsetX: CGFloat = 0 {
        didSet {
            guard labelOffsetX != oldValue else { return }
            setNeedsLayout()
        }
    }

    var labelOffsetY: CGFloat = 0 {
        didSet {
            guard labelOffsetY != oldValue else { return }
            setNeedsLayout()
        }
    }

    var symbolOffsetY: CGFloat = 0 {
        didSet {
            guard symbolOffsetY != oldValue else { return }
            setNeedsLayout()
        }
    }

    var centersByGlyphBounds = false {
        didSet {
            guard centersByGlyphBounds != oldValue else { return }
            setNeedsLayout()
        }
    }

    var secondaryText: String? {
        didSet {
            guard secondaryText != oldValue else { return }
            secondaryLabel.text = secondaryText
            secondaryLabel.isHidden = secondaryText == nil
            setNeedsLayout()
        }
    }

    var cornerTag: String? {
        didSet {
            guard cornerTag != oldValue else { return }
            cornerTagLabel.text = cornerTag
            cornerTagLabel.isHidden = cornerTag == nil
            setNeedsLayout()
        }
    }

    var isHighlighted = false {
        didSet {
            guard isHighlighted != oldValue else { return }
            updateColors()
            if highlightedSymbolName != nil {
                updateContent()
            }
        }
    }

    var isSelectedAccessibility = false {
        didSet {
            guard isSelectedAccessibility != oldValue else { return }
            updateAccessibilityTraits()
        }
    }

    var onAccessibilityActivate: (() -> Void)?

    var showsTopDivider = false {
        didSet {
            guard showsTopDivider != oldValue else { return }
            setNeedsLayout()
        }
    }

    var showsLeadingDivider = false {
        didSet {
            guard showsLeadingDivider != oldValue else { return }
            setNeedsLayout()
        }
    }

    private let activeTabPill = UIView()
    private let label = UILabel()
    private let secondaryLabel = UILabel()
    private let cornerTagLabel = UILabel()
    private let imageView = UIImageView()
    private let topDivider = UIView()
    private let leadingDivider = UIView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = true
        updateAccessibilityTraits()

        layer.cornerRadius = keycapCornerRadius
        layer.cornerCurve = .continuous

        activeTabPill.layer.cornerRadius = 8
        activeTabPill.layer.cornerCurve = .continuous
        activeTabPill.isUserInteractionEnabled = false
        activeTabPill.isHidden = true

        label.textAlignment = .center
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.65
        imageView.contentMode = .center
        secondaryLabel.textAlignment = .center
        secondaryLabel.font = .systemFont(ofSize: 11)
        secondaryLabel.isHidden = true
        cornerTagLabel.textAlignment = .right
        cornerTagLabel.font = .systemFont(ofSize: 13, weight: .regular, width: .compressed)
        cornerTagLabel.isHidden = true
        topDivider.backgroundColor = .gridHairline
        topDivider.isUserInteractionEnabled = false
        leadingDivider.backgroundColor = .gridHairline
        leadingDivider.isUserInteractionEnabled = false
        addSubview(activeTabPill)
        addSubview(label)
        addSubview(secondaryLabel)
        addSubview(cornerTagLabel)
        addSubview(imageView)
        addSubview(topDivider)
        addSubview(leadingDivider)
        registerForTraitChanges([UITraitDisplayScale.self, UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.updateColors()
            self.setNeedsLayout()
        }
        updateAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func accessibilityActivate() -> Bool {
        guard let onAccessibilityActivate else { return false }
        onAccessibilityActivate()
        return true
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let showsActiveTabPill = appearance == .grid && style == .active
        activeTabPill.isHidden = !showsActiveTabPill
        if showsActiveTabPill {
            activeTabPill.frame = bounds.insetBy(dx: 5, dy: 6)
        }

        if secondaryText == nil {
            let horizontalInset: CGFloat = (label.text?.count ?? 0) > 1 ? 3 : 2
            var frame = bounds.insetBy(dx: horizontalInset, dy: 0).offsetBy(dx: labelOffsetX, dy: labelOffsetY)
            if centersByGlyphBounds, let text = label.text, !text.isEmpty, let font = label.font {
                let offset = Self.opticalGlyphCenterOffset(for: text, font: font)
                frame = frame.offsetBy(dx: offset.x, dy: offset.y)
            }
            label.frame = frame
        } else {
            let secondaryHeight = min(16, bounds.height / 3)
            secondaryLabel.frame = CGRect(x: 2, y: 2, width: bounds.width - 4, height: secondaryHeight)
            label.frame = bounds.insetBy(dx: 2, dy: 0)
                .inset(by: UIEdgeInsets(top: secondaryHeight, left: 0, bottom: 2, right: 0))
        }
        if cornerTag != nil {
            let tagSize = cornerTagLabel.intrinsicContentSize
            cornerTagLabel.frame = CGRect(
                x: bounds.width - tagSize.width - 5.5,
                y: bounds.height - tagSize.height - 3,
                width: tagSize.width,
                height: tagSize.height
            )
        }
        imageView.frame = bounds.offsetBy(dx: 0, dy: symbolOffsetY)
        let hairline = 1 / max(traitCollection.displayScale, 1)
        let isGrid = appearance == .grid
        topDivider.isHidden = !isGrid || !showsTopDivider
        leadingDivider.isHidden = !isGrid || !showsLeadingDivider
        if isGrid {
            let topInset = showsTopDivider ? hairline : 0
            topDivider.frame = CGRect(x: 0, y: 0, width: bounds.width, height: hairline)
            leadingDivider.frame = CGRect(x: 0, y: topInset, width: hairline, height: max(0, bounds.height - topInset))
        }
    }

    static func opticalGlyphCenterOffset(for text: String, font: UIFont) -> CGPoint {
        let attr = NSAttributedString(string: text, attributes: [.font: font])
        let line = CTLineCreateWithAttributedString(attr)
        let typographicWidth = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        let imageBounds = CTLineGetImageBounds(line, nil)
        guard !imageBounds.isNull, !imageBounds.isEmpty, typographicWidth > 0 else { return .zero }
        let dx = typographicWidth / 2 - imageBounds.midX
        let capMid = (font.ascender + font.descender) / 2
        let dy = imageBounds.midY - capMid
        return CGPoint(x: dx, y: dy)
    }

    static func cjkPunctuationFont(ofSize size: CGFloat, weight: UIFont.Weight = .regular) -> UIFont {
        let name = weight == .medium || weight == .semibold ? "PingFangSC-Medium" : "PingFangSC-Regular"
        return UIFont(name: name, size: size) ?? .systemFont(ofSize: size, weight: weight)
    }

    private func updateAccessibilityTraits() {
        var traits: UIAccessibilityTraits = .keyboardKey
        if isSelectedAccessibility {
            traits.insert(.selected)
        }
        accessibilityTraits = traits
    }

    private func updateAppearance() {
        switch appearance {
        case .keycap:
            layer.cornerRadius = keycapCornerRadius
        case .grid:
            layer.cornerRadius = 0
        }
        updateColors()
        setNeedsLayout()
    }

    private func updateContent() {
        switch content {
        case .text(let text, let size, let weight, let caseSensitiveLayout):
            let resolvedWeight: UIFont.Weight = (appearance == .grid && style == .active) ? .semibold : weight
            let baseFont = UIFont.systemFont(ofSize: size, weight: resolvedWeight)
            if caseSensitiveLayout {
                let descriptor = baseFont.fontDescriptor.addingAttributes([
                    .featureSettings: [[
                        UIFontDescriptor.FeatureKey.type: kCaseSensitiveLayoutType,
                        UIFontDescriptor.FeatureKey.selector: kCaseSensitiveLayoutOnSelector,
                    ]],
                ])
                label.font = UIFont(descriptor: descriptor, size: size)
            } else {
                label.font = baseFont
            }
            label.text = text
            imageView.image = nil
        case .symbol(let name, let pointSize, let weight):
            label.text = nil
            let resolvedName = isHighlighted ? (highlightedSymbolName ?? name) : name
            imageView.image = UIImage(
                systemName: resolvedName,
                withConfiguration: UIImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
            )
        }
        setNeedsLayout()
    }

    private func updateColors() {
        switch appearance {
        case .keycap:
            switch style {
            case .character, .modifier, .active:
                backgroundColor = isHighlighted ? .keycapHighlightedFill : .keycapFill
            case .prominent:
                backgroundColor = isHighlighted ? UIColor.systemBlue.withAlphaComponent(0.70) : .systemBlue
            }
        case .grid:
            switch style {
            case .character:
                backgroundColor = isHighlighted ? .gridHighlightedKey : .gridCharacterKey
            case .modifier:
                backgroundColor = isHighlighted ? .gridHighlightedKey : .gridModifierKey
            case .active:
                // Only activeTabPill highlights on press so opacity never double-stacks.
                backgroundColor = .gridModifierKey
            case .prominent:
                backgroundColor = isHighlighted ? UIColor.systemBlue.withAlphaComponent(0.70) : .systemBlue
            }
        }
        activeTabPill.backgroundColor = isHighlighted ? .gridHighlightedKey : .gridActiveTabPill
        let foreground: UIColor = style == .prominent ? .white : .label
        label.textColor = foreground
        secondaryLabel.textColor = style == .prominent ? .white : .secondaryLabel
        cornerTagLabel.textColor = .spaceBadgeTint
        imageView.tintColor = foreground
    }
}

extension UIColor {
    /// Keyboard extensions ignore touches on fully transparent pixels.
    static let hitTestClear = UIColor(white: 1, alpha: 0.001)

    static let keycapFill = UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.16) : .white
    }

    static let keycapHighlightedFill = UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(white: 1, alpha: 0.30)
            : UIColor(red: 204.0 / 255.0, green: 206.0 / 255.0, blue: 213.0 / 255.0, alpha: 1)
    }

    static let keycapCalloutFill = UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(white: 0.38, alpha: 1.0) : .white
    }

    static let keycapCalloutStroke = UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.10) : UIColor(white: 0, alpha: 0.06)
    }

    static let scrollCueTint = UIColor { traits in
        let highContrast = traits.accessibilityContrast == .high
        if traits.userInterfaceStyle == .dark {
            return UIColor(white: 1, alpha: highContrast ? 0.90 : 0.62)
        }
        return UIColor(white: 0, alpha: highContrast ? 0.85 : 0.56)
    }

    static let spaceBadgeTint = UIColor { traits in
        let highContrast = traits.accessibilityContrast == .high
        if traits.userInterfaceStyle == .dark {
            return UIColor(white: 1, alpha: highContrast ? 0.68 : 0.34)
        }
        return UIColor(white: 0, alpha: highContrast ? 0.62 : 0.28)
    }

    static let gridCharacterKey = UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.17) : UIColor(white: 1, alpha: 0.96)
    }

    static let gridModifierKey = UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.09) : UIColor(white: 0, alpha: 0.05)
    }

    static let gridActiveTabPill = UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.16) : UIColor(white: 1, alpha: 0.92)
    }

    static let gridHighlightedKey = UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.30) : UIColor(white: 0, alpha: 0.14)
    }

    static let gridHairline = UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.09) : UIColor(white: 0, alpha: 0.08)
    }

    static let barDivider = UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.08) : UIColor(white: 0, alpha: 0.07)
    }

    static let suggestionText = UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(white: 1, alpha: 0.62)
            : UIColor(white: 0, alpha: 0.68)
    }
}
