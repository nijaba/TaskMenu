import AppKit

/// The one-time thank-you card between the task list and the add-task field.
/// `SupportCard` decides when it shows.
@MainActor
final class SupportCardView: NSView {
    var onLeaveTip: (() -> Void)?
    var onDecline: (() -> Void)?
    private let message = TaskMenuAppKit.label(
        "TaskMenu is free and open source. If it helps you, you can leave a tip.",
        font: .systemFont(ofSize: 15),
        lines: 0
    )
    private let buttons = NSStackView()
    /// Below each other, both buttons are as wide as the card's content.
    private var fullWidthButtons: [NSLayoutConstraint] = []

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        // Without this the pane would shrink around the card's text. A
        // minimum, so that the card doesn't hold a bigger popover back, and
        // below the priority of the list's width, for narrower panes.
        let minimumWidth = widthAnchor.constraint(greaterThanOrEqualToConstant: TaskMenuMetrics.popoverWidth)
        minimumWidth.priority = NSLayoutConstraint.Priority(rawValue: NSLayoutConstraint.Priority.windowSizeStayPut.rawValue - 2)
        minimumWidth.isActive = true

        // The list scrolls under this line, like under the header's.
        let separator = TaskMenuAppKit.separator()
        addSubview(separator)
        NSLayoutConstraint.activate([
            separator.topAnchor.constraint(equalTo: topAnchor),
            separator.leadingAnchor.constraint(equalTo: leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: trailingAnchor)
        ])

        // `NSBox` resolves its fill as it draws, so it follows light and dark.
        let box = NSBox()
        box.boxType = .custom
        box.titlePosition = .noTitle
        box.borderWidth = 0
        box.cornerRadius = 12
        box.fillColor = .quaternarySystemFill
        box.contentViewMargins = .zero
        addSubview(box)
        box.translatesAutoresizingMaskIntoConstraints = false
        // Below the window's stay-put priority, so that the card never keeps a
        // pane from getting too low for it, which is when it leaves.
        let bottom = box.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10)
        bottom.priority = NSLayoutConstraint.Priority(rawValue: NSLayoutConstraint.Priority.windowSizeStayPut.rawValue - 2)
        NSLayoutConstraint.activate([
            box.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            box.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            box.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            bottom
        ])

        let heart = NSImageView(image: TaskMenuAppKit.symbol("heart.fill", pointSize: 28) ?? NSImage())
        heart.contentTintColor = .systemPink
        heart.setAccessibilityElement(false)
        heart.setContentHuggingPriority(.required, for: .horizontal)
        heart.setContentCompressionResistancePriority(.required, for: .horizontal)

        message.preferredMaxLayoutWidth = Self.messageWidth(in: TaskMenuMetrics.popoverWidth)
        message.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let top = NSStackView(views: [heart, message])
        top.alignment = .centerY
        top.spacing = 12

        let leaveTip = TaskMenuActionButton(title: "Leave a Tip") { [weak self] in self?.onLeaveTip?() }
        let decline = TaskMenuActionButton(title: "No Thanks") { [weak self] in self?.onDecline?() }
        for button in [leaveTip, decline] {
            button.isBordered = true
            button.bezelStyle = .rounded
            button.controlSize = .large
            button.font = .systemFont(ofSize: 14)
        }
        buttons.addArrangedSubview(decline)
        buttons.addArrangedSubview(leaveTip)
        buttons.distribution = .fillEqually
        buttons.spacing = 10
        fullWidthButtons = [decline, leaveTip].map { $0.widthAnchor.constraint(equalTo: buttons.widthAnchor) }

        let stack = NSStackView(views: [top, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        buttons.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        box.addSubview(stack)
        TaskMenuAppKit.pin(stack, to: box, insets: NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16))

        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Support TaskMenu")
        // The list gives up the room, not the card.
        setContentHuggingPriority(.required, for: .vertical)
        setContentCompressionResistancePriority(.required, for: .vertical)
    }

    /// What the card's margins and the heart leave for the text.
    private static func messageWidth(in width: CGFloat) -> CGFloat { width - 98 }

    override func layout() {
        let width = Self.messageWidth(in: bounds.width > 0 ? bounds.width : TaskMenuMetrics.popoverWidth)
        if message.preferredMaxLayoutWidth != width { message.preferredMaxLayoutWidth = width }
        // Below each other in a narrow pane.
        let orientation: NSUserInterfaceLayoutOrientation = bounds.width > 0 && bounds.width < 300 ? .vertical : .horizontal
        if buttons.orientation != orientation {
            if orientation == .horizontal { NSLayoutConstraint.deactivate(fullWidthButtons) }
            buttons.orientation = orientation
            buttons.alignment = orientation == .vertical ? .leading : .centerY
            if orientation == .vertical { NSLayoutConstraint.activate(fullWidthButtons) }
        }
        super.layout()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}
