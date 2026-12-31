import KeyboardCore
import UIKit

/// Takes the place of the keys while an action is being picked, checked or run.
final class QuickActionPanelView: UIView {
    struct Tile: Equatable {
        var id: String
        var title: String
        var symbolName: String
    }

    struct Card: Equatable {
        struct Row: Equatable {
            var field: QuickActionField
            var value: String?
            var detail: String?
            var placeholder: String
        }

        var title: String
        var symbolName: String
        var heard: String
        var rows: [Row]
        var confirmTitle: String
        var canConfirm: Bool
        var isRunning: Bool
        var problem: String?
    }

    struct Option: Equatable {
        var id: String
        var title: String
        var detail: String
        var isSelected: Bool
    }

    enum Content: Equatable {
        case capture(bar: DictationBarView.Mode, tiles: [Tile], selectedID: String?, notice: String?)
        case working(String)
        case card(Card)
        case options(title: String, options: [Option], otherTitle: String?)
        case due(QuickActionDue?)
        case duration(TimeInterval?)
    }

    var content: Content? {
        didSet {
            guard content != oldValue else { return }
            apply(previous: oldValue)
        }
    }

    var isCompactHeight = false {
        didSet {
            guard isCompactHeight != oldValue else { return }
            apply(previous: nil)
        }
    }

    var onStop: (() -> Void)?
    var onCancel: (() -> Void)?
    var onSpeak: (() -> Void)?
    var onSelectTile: ((String) -> Void)?
    var onAddAction: (() -> Void)?
    var onTypeInstead: (() -> Void)?
    var onEditField: ((QuickActionField) -> Void)?
    var onConfirm: (() -> Void)?
    var onSelectOption: ((String) -> Void)?
    var onOtherOption: (() -> Void)?
    var onBack: (() -> Void)?
    var onPickDue: ((QuickActionDue?) -> Void)?
    var onPickDuration: ((TimeInterval) -> Void)?

    /// Mechanical keycaps put a coloured case behind the panel, where the usual translucent keys are hard to read on.
    var isOnMechanicalCase = false
    private var tileFill: UIColor { isOnMechanicalCase ? .mechanicalCaseTile : .gridCharacterKey }

    private var tileColumns = 2

    private let listeningBar = DictationBarView()
    private let page = UIStackView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .hitTestClear

        listeningBar.accentColor = .systemBlue
        listeningBar.listeningPlaceholder = "Say what you want…"
        listeningBar.onStop = { [weak self] in self?.onStop?() }
        listeningBar.onCancel = { [weak self] in self?.onCancel?() }
        listeningBar.onDismissBanner = { [weak self] in self?.onCancel?() }
        listeningBar.onPrompt = { [weak self] in self?.onSpeak?() }

        page.axis = .vertical
        page.translatesAutoresizingMaskIntoConstraints = false
        addSubview(page)
        NSLayoutConstraint.activate([
            page.leftAnchor.constraint(equalTo: safeAreaLayoutGuide.leftAnchor, constant: 8),
            page.rightAnchor.constraint(equalTo: safeAreaLayoutGuide.rightAnchor, constant: -8),
            page.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            page.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        // Docked to one side, the panel is narrow whatever the screen is.
        let columns = bounds.width >= 560 ? 3 : 2
        if columns != tileColumns {
            tileColumns = columns
            if case .capture = content { apply(previous: nil) }
        }
        super.layoutSubviews()
    }

    // MARK: - Pages

    private func apply(previous: Content?) {
        // The level changes many times a second. Rebuilding the tiles each time would cancel a tap on them.
        if case .capture(let bar, let tiles, let selected, let notice) = content,
           case .capture(_, tiles, selected, notice) = previous {
            listeningBar.mode = bar
            return
        }
        page.arrangedSubviews.forEach { $0.removeFromSuperview() }
        page.spacing = isCompactHeight ? 4 : 6
        switch content {
        case .capture(let bar, let tiles, let selectedID, let notice):
            showCapture(bar: bar, tiles: tiles, selectedID: selectedID, notice: notice)
        case .working(let heard):
            showWorking(heard)
        case .card(let card):
            show(card)
        case .options(let title, let options, let otherTitle):
            showOptions(title: title, options: options, otherTitle: otherTitle)
        case .due(let due):
            showDue(due)
        case .duration(let duration):
            showDuration(duration)
        case nil:
            break
        }
    }

    private func showCapture(bar: DictationBarView.Mode, tiles: [Tile], selectedID: String?, notice: String?) {
        listeningBar.mode = bar
        let barRow = UIView()
        barRow.heightAnchor.constraint(equalToConstant: isCompactHeight ? 32 : 40).isActive = true
        listeningBar.translatesAutoresizingMaskIntoConstraints = false
        barRow.addSubview(listeningBar)
        NSLayoutConstraint.activate([
            // The bar insets its own pill, which should line up with the tiles.
            listeningBar.leftAnchor.constraint(equalTo: barRow.leftAnchor, constant: -8),
            listeningBar.rightAnchor.constraint(equalTo: barRow.rightAnchor, constant: 8),
            listeningBar.topAnchor.constraint(equalTo: barRow.topAnchor),
            listeningBar.bottomAnchor.constraint(equalTo: barRow.bottomAnchor),
        ])
        page.addArrangedSubview(barRow)

        if let notice {
            let label = Self.label(notice, font: .systemFont(ofSize: 13), color: .secondaryLabel)
            label.textAlignment = .center
            label.numberOfLines = 2
            page.addArrangedSubview(label)
        }

        let grid = UIStackView()
        grid.axis = .vertical
        grid.spacing = 6
        grid.distribution = .fillEqually
        var buttons: [UIView] = tiles.map { tile in
            tileButton(title: tile.title, symbolName: tile.symbolName, isSelected: tile.id == selectedID) { [weak self] in
                self?.onSelectTile?(tile.id)
            }
        }
        buttons.append(tileButton(title: "Add Shortcut", symbolName: "plus", isSelected: false) { [weak self] in
            self?.onAddAction?()
        })
        let columns = tileColumns
        for start in stride(from: 0, to: buttons.count, by: columns) {
            var cells = Array(buttons[start..<min(start + columns, buttons.count)])
            while cells.count < columns { cells.append(UIView()) }
            let row = UIStackView(arrangedSubviews: cells)
            row.spacing = 6
            row.distribution = .fillEqually
            row.heightAnchor.constraint(greaterThanOrEqualToConstant: isCompactHeight ? 34 : 44).isActive = true
            grid.addArrangedSubview(row)
        }
        page.addArrangedSubview(scrolling(grid, fillsHeight: true))

        let typeButton = textButton("Type Instead", symbolName: "keyboard", color: .secondaryLabel) { [weak self] in
            self?.onTypeInstead?()
        }
        typeButton.heightAnchor.constraint(equalToConstant: isCompactHeight ? 30 : 36).isActive = true
        page.addArrangedSubview(typeButton)
    }

    private func showWorking(_ heard: String) {
        let spinner = UIActivityIndicatorView(style: .medium)
        spinner.startAnimating()
        let label = Self.label("“\(heard)”", font: .systemFont(ofSize: 15), color: .secondaryLabel)
        label.textAlignment = .center
        label.numberOfLines = 3
        let stack = UIStackView(arrangedSubviews: [spinner, label])
        stack.axis = .vertical
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        let container = UIView()
        container.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            stack.leftAnchor.constraint(equalTo: container.leftAnchor, constant: 16),
            stack.rightAnchor.constraint(equalTo: container.rightAnchor, constant: -16),
        ])
        page.addArrangedSubview(container)
        page.addArrangedSubview(bottomRow([grayButton("Cancel") { [weak self] in self?.onCancel?() }]))
    }

    private func show(_ card: Card) {
        if !card.heard.isEmpty {
            let heard = Self.label("“\(card.heard)”", font: .systemFont(ofSize: 13), color: .secondaryLabel)
            heard.heightAnchor.constraint(equalToConstant: isCompactHeight ? 18 : 24).isActive = true
            page.addArrangedSubview(inset(heard))
        }

        let list = UIStackView()
        list.axis = .vertical
        let icon = Self.icon(card.symbolName)
        let header = UIStackView(arrangedSubviews: [icon, Self.label(card.title, font: .systemFont(ofSize: 15, weight: .semibold))])
        header.spacing = 10
        header.alignment = .center
        header.heightAnchor.constraint(equalToConstant: isCompactHeight ? 30 : 38).isActive = true
        list.addArrangedSubview(header)
        for row in card.rows {
            list.addArrangedSubview(Self.hairline())
            list.addArrangedSubview(rowButton(row, isEnabled: !card.isRunning))
        }
        page.addArrangedSubview(cardBackground(list))

        if let problem = card.problem {
            let label = Self.label(problem, font: .systemFont(ofSize: 13), color: .systemRed)
            label.numberOfLines = 2
            label.setContentCompressionResistancePriority(.required, for: .vertical)
            page.addArrangedSubview(inset(label))
        }

        let cancel = grayButton("Cancel") { [weak self] in self?.onCancel?() }
        let confirm = filledButton(card.confirmTitle, isBusy: card.isRunning) { [weak self] in self?.onConfirm?() }
        confirm.isEnabled = card.canConfirm && !card.isRunning
        let buttons = bottomRow([cancel, confirm], equalWidths: false)
        confirm.widthAnchor.constraint(equalTo: cancel.widthAnchor, multiplier: 1.6).isActive = true
        page.addArrangedSubview(buttons)
    }

    private func showOptions(title: String, options: [Option], otherTitle: String?) {
        page.addArrangedSubview(titleLabel(title))
        let list = UIStackView()
        list.axis = .vertical
        for (index, option) in options.enumerated() {
            if index > 0 { list.addArrangedSubview(Self.hairline()) }
            let row = PanelButton { [weak self] in self?.onSelectOption?(option.id) }
            let name = Self.label(option.title, font: .systemFont(ofSize: 16))
            let detail = Self.label(option.detail, font: .systemFont(ofSize: 13), color: .secondaryLabel)
            detail.setContentHuggingPriority(.required, for: .horizontal)
            var views: [UIView] = [name, detail]
            if option.isSelected { views.append(Self.icon("checkmark", size: 14)) }
            row.embed(views)
            row.accessibilityLabel = "\(option.title), \(option.detail)"
            row.heightAnchor.constraint(equalToConstant: isCompactHeight ? 40 : 46).isActive = true
            list.addArrangedSubview(row)
        }
        page.addArrangedSubview(cardBackground(list))
        var buttons: [UIButton] = [grayButton("Back") { [weak self] in self?.onBack?() }]
        if let otherTitle { buttons.append(grayButton(otherTitle) { [weak self] in self?.onOtherOption?() }) }
        page.addArrangedSubview(bottomRow(buttons))
    }

    private func showDue(_ due: QuickActionDue?) {
        let picker = UIDatePicker()
        picker.preferredDatePickerStyle = .wheels
        picker.minimumDate = Calendar.current.startOfDay(for: Date())
        picker.date = due?.date ?? Calendar.current.date(byAdding: .hour, value: 1, to: Date()) ?? Date()
        let modes = UISegmentedControl(items: ["Day", "Day and Time"])
        let startsWithTime = due?.hasTime ?? true
        modes.selectedSegmentIndex = startsWithTime ? 1 : 0
        picker.datePickerMode = startsWithTime ? .dateAndTime : .date
        picker.minuteInterval = 5
        modes.addAction(UIAction { [weak picker, weak modes] _ in
            picker?.datePickerMode = modes?.selectedSegmentIndex == 1 ? .dateAndTime : .date
        }, for: .valueChanged)
        modes.heightAnchor.constraint(equalToConstant: isCompactHeight ? 28 : 32).isActive = true
        page.addArrangedSubview(modes)
        page.addArrangedSubview(clipping(picker))
        page.addArrangedSubview(bottomRow([
            grayButton("No Date") { [weak self] in self?.onPickDue?(nil) },
            filledButton("Set") { [weak self, weak picker, weak modes] in
                guard let picker else { return }
                let hasTime = modes?.selectedSegmentIndex == 1
                let date = hasTime ? picker.date : Calendar.current.startOfDay(for: picker.date)
                self?.onPickDue?(QuickActionDue(date: date, hasTime: hasTime))
            },
        ]))
    }

    private func showDuration(_ duration: TimeInterval?) {
        let picker = DurationPicker(duration: duration ?? 300)
        page.addArrangedSubview(titleLabel("How long?"))
        page.addArrangedSubview(clipping(picker))
        page.addArrangedSubview(bottomRow([
            grayButton("Back") { [weak self] in self?.onBack?() },
            filledButton("Set") { [weak self, weak picker] in
                guard let picker, picker.duration > 0 else { return }
                self?.onPickDuration?(picker.duration)
            },
        ]))
    }

    // MARK: - Pieces

    private var buttonHeight: CGFloat { isCompactHeight ? 36 : 44 }

    private func tileButton(title: String, symbolName: String, isSelected: Bool, action: @escaping () -> Void) -> UIView {
        let button = PanelButton(action: action)
        button.layer.cornerRadius = 10
        button.layer.cornerCurve = .continuous
        button.normalFill = isSelected ? UIColor.systemBlue.withAlphaComponent(0.18) : tileFill
        button.embed([Self.icon(symbolName), Self.label(title, font: .systemFont(ofSize: 15, weight: .medium))], inset: 12)
        button.accessibilityLabel = title
        button.accessibilityTraits = isSelected ? [.button, .selected] : .button
        return button
    }

    private func rowButton(_ row: Card.Row, isEnabled: Bool) -> UIView {
        let button = PanelButton { [weak self] in self?.onEditField?(row.field) }
        button.isEnabled = isEnabled
        let name = Self.label(row.field.displayName, font: .systemFont(ofSize: 13), color: .secondaryLabel)
        name.widthAnchor.constraint(equalToConstant: 74).isActive = true
        let value = Self.label(
            row.value ?? row.placeholder,
            font: .systemFont(ofSize: 15),
            color: row.value == nil ? .tertiaryLabel : .label
        )
        value.numberOfLines = 3
        var views: [UIView] = [name, value]
        if let detail = row.detail {
            let label = Self.label(detail, font: .systemFont(ofSize: 13), color: .secondaryLabel)
            label.setContentHuggingPriority(.required, for: .horizontal)
            label.setContentCompressionResistancePriority(.required, for: .horizontal)
            views.append(label)
        }
        views.append(Self.icon("chevron.right", size: 11, color: .tertiaryLabel))
        button.embed(views, verticalInset: 7)
        button.accessibilityLabel = "\(row.field.displayName), \(row.value ?? row.placeholder)"
        button.accessibilityHint = "Changes this detail"
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: isCompactHeight ? 34 : 42).isActive = true
        return button
    }

    private func bottomRow(_ buttons: [UIButton], equalWidths: Bool = true) -> UIStackView {
        let row = UIStackView(arrangedSubviews: buttons)
        row.spacing = 8
        row.distribution = equalWidths ? .fillEqually : .fill
        row.heightAnchor.constraint(equalToConstant: buttonHeight).isActive = true
        return row
    }

    private func grayButton(_ title: String, action: @escaping () -> Void) -> UIButton {
        button(title, background: .gridHighlightedKey, foreground: .label, action: action)
    }

    private func filledButton(_ title: String, isBusy: Bool = false, action: @escaping () -> Void) -> UIButton {
        let button = button(title, background: .systemBlue, foreground: .white, action: action)
        button.configuration?.showsActivityIndicator = isBusy
        return button
    }

    private func button(
        _ title: String,
        background: UIColor,
        foreground: UIColor,
        action: @escaping () -> Void
    ) -> UIButton {
        var configuration = UIButton.Configuration.filled()
        configuration.attributedTitle = AttributedString(
            title,
            attributes: AttributeContainer([.font: UIFont.systemFont(ofSize: 16, weight: .semibold)])
        )
        configuration.titleLineBreakMode = .byTruncatingTail
        configuration.baseBackgroundColor = background
        configuration.baseForegroundColor = foreground
        configuration.background.cornerRadius = 10
        configuration.cornerStyle = .fixed
        configuration.contentInsets = .init(top: 0, leading: 8, bottom: 0, trailing: 8)
        configuration.imagePadding = 6
        return UIButton(configuration: configuration, primaryAction: UIAction { _ in action() })
    }

    private func textButton(_ title: String, symbolName: String, color: UIColor, action: @escaping () -> Void) -> UIButton {
        var configuration = UIButton.Configuration.plain()
        configuration.attributedTitle = AttributedString(
            title,
            attributes: AttributeContainer([.font: UIFont.systemFont(ofSize: 14, weight: .medium)])
        )
        configuration.image = UIImage(systemName: symbolName, withConfiguration: UIImage.SymbolConfiguration(pointSize: 13))
        configuration.imagePadding = 6
        configuration.baseForegroundColor = color
        configuration.background.backgroundColor = .hitTestClear
        return UIButton(configuration: configuration, primaryAction: UIAction { _ in action() })
    }

    private func titleLabel(_ title: String) -> UIView {
        let label = Self.label(title, font: .systemFont(ofSize: 15, weight: .semibold))
        label.heightAnchor.constraint(equalToConstant: isCompactHeight ? 24 : 32).isActive = true
        return inset(label)
    }

    private func inset(_ content: UIView) -> UIView {
        let stack = UIStackView(arrangedSubviews: [content])
        stack.isLayoutMarginsRelativeArrangement = true
        stack.layoutMargins = UIEdgeInsets(top: 0, left: 12, bottom: 0, right: 12)
        return stack
    }

    private func cardBackground(_ list: UIStackView) -> UIView {
        let scroll = scrolling(list, fillsHeight: false)
        scroll.backgroundColor = tileFill
        scroll.layer.cornerRadius = 12
        scroll.layer.cornerCurve = .continuous
        list.isLayoutMarginsRelativeArrangement = true
        list.layoutMargins = UIEdgeInsets(top: 0, left: 12, bottom: 0, right: 12)
        return scroll
    }

    private func scrolling(_ content: UIView, fillsHeight: Bool) -> UIScrollView {
        let scroll = UIScrollView()
        scroll.alwaysBounceVertical = false
        scroll.delaysContentTouches = false
        scroll.topEdgeEffect.isHidden = true
        scroll.bottomEdgeEffect.isHidden = true
        content.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(content)
        NSLayoutConstraint.activate([
            content.leftAnchor.constraint(equalTo: scroll.contentLayoutGuide.leftAnchor),
            content.rightAnchor.constraint(equalTo: scroll.contentLayoutGuide.rightAnchor),
            content.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            content.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            content.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor),
        ])
        if fillsHeight {
            let fill = content.heightAnchor.constraint(greaterThanOrEqualTo: scroll.frameLayoutGuide.heightAnchor)
            fill.priority = .defaultHigh
            fill.isActive = true
        }
        scroll.setContentHuggingPriority(.defaultLow, for: .vertical)
        return scroll
    }

    private func clipping(_ picker: UIView) -> UIView {
        let container = UIView()
        container.clipsToBounds = true
        picker.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(picker)
        NSLayoutConstraint.activate([
            picker.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            picker.widthAnchor.constraint(lessThanOrEqualTo: container.widthAnchor),
            picker.topAnchor.constraint(equalTo: container.topAnchor),
            picker.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        picker.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        container.setContentHuggingPriority(.defaultLow, for: .vertical)
        return container
    }

    private static func label(_ text: String, font: UIFont, color: UIColor = .label) -> UILabel {
        let label = UILabel()
        label.text = text
        label.font = font
        label.textColor = color
        return label
    }

    private static func icon(_ name: String, size: CGFloat = 16, color: UIColor = .systemBlue) -> UIImageView {
        let view = UIImageView(image: UIImage(
            systemName: name,
            withConfiguration: UIImage.SymbolConfiguration(pointSize: size, weight: .medium)
        ))
        view.tintColor = color
        view.contentMode = .center
        view.setContentHuggingPriority(.required, for: .horizontal)
        view.setContentCompressionResistancePriority(.required, for: .horizontal)
        if size >= 16 { view.widthAnchor.constraint(equalToConstant: 24).isActive = true }
        return view
    }

    private static func hairline() -> UIView {
        let line = UIView()
        line.backgroundColor = .gridHairline
        line.heightAnchor.constraint(equalToConstant: 1).isActive = true
        return line
    }
}

/// A tappable row or tile holding a horizontal stack.
private final class PanelButton: UIControl {
    var normalFill: UIColor = .hitTestClear {
        didSet { backgroundColor = normalFill }
    }

    override var isHighlighted: Bool {
        didSet { backgroundColor = isHighlighted ? .gridHighlightedKey : normalFill }
    }

    init(action: @escaping () -> Void) {
        super.init(frame: .zero)
        backgroundColor = normalFill
        isAccessibilityElement = true
        accessibilityTraits = .button
        addAction(UIAction { _ in action() }, for: .touchUpInside)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func embed(_ views: [UIView], inset: CGFloat = 0, verticalInset: CGFloat = 0) {
        let stack = UIStackView(arrangedSubviews: views)
        stack.spacing = 10
        stack.alignment = .center
        stack.isUserInteractionEnabled = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leftAnchor.constraint(equalTo: leftAnchor, constant: inset),
            stack.rightAnchor.constraint(equalTo: rightAnchor, constant: -inset),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: verticalInset),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -verticalInset),
        ])
    }
}

/// Hours, minutes and seconds. `UIDatePicker` has no seconds.
private final class DurationPicker: UIPickerView, UIPickerViewDataSource, UIPickerViewDelegate {
    private let columns: [(count: Int, unit: String, seconds: Int)] = [(24, "hr", 3600), (60, "min", 60), (60, "sec", 1)]

    init(duration: TimeInterval) {
        super.init(frame: .zero)
        dataSource = self
        delegate = self
        let total = min(Int(duration), 86_399)
        selectRow(total / 3600, inComponent: 0, animated: false)
        selectRow(total % 3600 / 60, inComponent: 1, animated: false)
        selectRow(total % 60, inComponent: 2, animated: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    var duration: TimeInterval {
        TimeInterval(columns.indices.reduce(0) { $0 + selectedRow(inComponent: $1) * columns[$1].seconds })
    }

    func numberOfComponents(in pickerView: UIPickerView) -> Int { columns.count }

    func pickerView(_ pickerView: UIPickerView, numberOfRowsInComponent component: Int) -> Int { columns[component].count }

    func pickerView(_ pickerView: UIPickerView, titleForRow row: Int, forComponent component: Int) -> String? {
        "\(row) \(columns[component].unit)"
    }

    func pickerView(_ pickerView: UIPickerView, widthForComponent component: Int) -> CGFloat { 96 }
}

private extension UIColor {
    static let mechanicalCaseTile = UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(white: 0.12, alpha: 0.85) : UIColor(white: 1, alpha: 0.85)
    }
}
