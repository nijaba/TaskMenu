#if !APP_STORE_BUILD
import AppKit

/// The "Support TaskMenu" window, from Settings and the thank-you card. Not in
/// Mac App Store builds: App Review guideline 3.1.1 wants tips there to go
/// through In-App Purchase, which this version doesn't have.
@MainActor
final class SupportWindowController: NSWindowController {
    static let contentWidth: CGFloat = 380

    private let paymentStack = NSStackView()
    private let openURL: (URL) -> Void
    private let onTip: () -> Void

    init(openURL: @escaping (URL) -> Void = { NSWorkspace.shared.open($0) }, onTip: @escaping () -> Void) {
        self.openURL = openURL
        self.onTip = onTip
        super.init(window: Self.makeWindow())
        buildContent()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func showSupport() {
        guard let window else { return }
        if !window.isVisible { window.center() }
        showWindow(nil)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    /// ⌘W, as in Settings.
    @objc func closeSettingsWindow(_ sender: Any?) {
        window?.performClose(sender)
    }

    /// Esc.
    @objc func cancel(_ sender: Any?) {
        window?.performClose(sender)
    }

    private static func makeWindow() -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: contentWidth, height: 280),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "Support TaskMenu"
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        return window
    }

    private func buildContent() {
        let icon = NSImageView(image: NSApplication.shared.applicationIconImage)
        icon.setAccessibilityElement(false)
        icon.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: 72),
            icon.heightAnchor.constraint(equalToConstant: 72)
        ])
        let headline = TaskMenuAppKit.label(
            "TaskMenu is free and open source",
            font: .systemFont(ofSize: 17, weight: .semibold)
        )
        let message = centeredLabel("If it helps you, you can leave a tip. Tips help keep it going and don't unlock anything.")

        paymentStack.orientation = .vertical
        paymentStack.alignment = .centerX
        paymentStack.spacing = 10

        let stack = NSStackView(views: [icon, headline, message, paymentStack])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 6
        stack.setCustomSpacing(10, after: icon)
        stack.setCustomSpacing(20, after: message)

        let content = NSView()
        content.addSubview(stack)
        TaskMenuAppKit.pin(stack, to: content, insets: NSEdgeInsets(top: 20, left: 24, bottom: 24, right: 24))
        content.widthAnchor.constraint(equalToConstant: Self.contentWidth).isActive = true
        window?.contentView = content
        renderPayment()
    }

    private func centeredLabel(_ text: String, small: Bool = false) -> NSTextField {
        let label = TaskMenuAppKit.label(
            text,
            font: .systemFont(ofSize: small ? NSFont.smallSystemFontSize : NSFont.systemFontSize),
            color: .secondaryLabelColor,
            lines: 0
        )
        label.alignment = .center
        label.preferredMaxLayoutWidth = Self.contentWidth - 48
        return label
    }

    private func setPayment(_ views: [NSView]) {
        for view in paymentStack.arrangedSubviews {
            paymentStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        views.forEach(paymentStack.addArrangedSubview)
        fitWindow()
    }

    /// Follows the content's height, keeping the title bar where it is.
    private func fitWindow() {
        guard let window, let content = window.contentView else { return }
        content.layoutSubtreeIfNeeded()
        let size = window.frameRect(forContentRect: NSRect(origin: .zero, size: content.fittingSize)).size
        var frame = window.frame
        guard frame.size != size else { return }
        frame.origin.y += frame.height - size.height
        frame.size = size
        window.setFrame(frame, display: true)
    }

    private func renderPayment() {
        let button = SettingsButton(title: "Buy Me a Coffee") { [weak self] in
            guard let self else { return }
            openURL(Constants.coffeeURL)
            onTip()
            window?.close()
        }
        button.controlSize = .large
        button.keyEquivalent = "\r"
        setPayment([button, centeredLabel("Opens buymeacoffee.com in your browser.", small: true)])
    }
}
#endif
