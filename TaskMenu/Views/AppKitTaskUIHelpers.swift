import AppKit
import Observation

@MainActor
enum TaskMenuMetrics {
    /// Width of one task-list pane, and of the popover in every single-pane state.
    static let popoverWidth: CGFloat = 320
    /// Hairline between the two panes of the side-by-side layout.
    static let paneDividerWidth: CGFloat = 1
    /// Popover width while two panes are shown: two panes plus the divider.
    static var sideBySidePopoverWidth: CGFloat { popoverWidth * 2 + paneDividerWidth }
    static let signedInPopoverHeight: CGFloat = 480
    /// The signed-in popover's size until it is dragged, and the least it
    /// can be dragged to.
    static func minimumPopoverSize(sideBySide: Bool) -> NSSize {
        NSSize(width: sideBySide ? sideBySidePopoverWidth : popoverWidth, height: signedInPopoverHeight)
    }
    /// Room for the panes and every strip that can show around them, and
    /// never smaller than with one list.
    static func minimumPopoverSize(panes: WindowPaneLayout) -> NSSize {
        return NSSize(
            width: max(CGFloat(panes.minimumSize.width), popoverWidth),
            height: max(CGFloat(panes.minimumSize.height) + stripsHeight, signedInPopoverHeight)
        )
    }
    static let signedOutPopoverHeight: CGFloat = 324
    static let loadingPopoverHeight: CGFloat = 180
    static let errorStripHeight: CGFloat = 34
    static let syncStripHeight: CGFloat = 36
    static let demoBannerHeight: CGFloat = 34
    /// All that can show around the lists at once.
    static let stripsHeight = errorStripHeight + syncStripHeight + demoBannerHeight
    /// From this popover width with one list, an open task shows beside it.
    static let editorBesideMinimumWidth: CGFloat = 560
    /// How far under that width it stays, so that a size on the limit does not
    /// flip back and forth.
    static let editorBesideSlack: CGFloat = 16
    static let taskIndentWidth: CGFloat = 20
}

@MainActor
enum TaskMenuAppKit {
    static func symbol(
        _ name: String,
        pointSize: CGFloat,
        weight: NSFont.Weight = .regular,
        accessibilityDescription: String? = nil
    ) -> NSImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: accessibilityDescription)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight))
    }

    static func pin(
        _ view: NSView,
        to container: NSView,
        insets: NSEdgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)
    ) {
        view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: insets.left),
            view.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -insets.right),
            view.topAnchor.constraint(equalTo: container.topAnchor, constant: insets.top),
            view.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -insets.bottom)
        ])
    }

    static func label(
        _ text: String,
        font: NSFont = .systemFont(ofSize: NSFont.systemFontSize),
        color: NSColor = .labelColor,
        lines: Int = 1
    ) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = font
        label.textColor = color
        label.maximumNumberOfLines = lines
        label.lineBreakMode = lines == 1 ? .byTruncatingTail : .byWordWrapping
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }

    static func spacer() -> NSView {
        let view = NSView()
        view.setContentHuggingPriority(.defaultLow, for: .horizontal)
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return view
    }

    static func separator() -> NSView {
        let box = NSBox()
        box.boxType = .separator
        box.translatesAutoresizingMaskIntoConstraints = false
        return box
    }

    static func configureTaskListScrollIndicators(_ scrollView: NSScrollView) {
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
    }

    static func observeAppState(
        _ track: @escaping @MainActor () -> Void,
        onChange: @escaping @MainActor () -> Void
    ) {
        withObservationTracking {
            MainActor.assumeIsolated {
                track()
            }
        } onChange: {
            Task { @MainActor in
                onChange()
            }
        }
    }
}

@MainActor
final class TaskMenuAppStateObserver {
    private var observationToken = 0

    func observe(
        _ track: @escaping @MainActor () -> Void,
        onChange: @escaping @MainActor () -> Void
    ) {
        observationToken += 1
        let token = observationToken
        TaskMenuAppKit.observeAppState(track) { [weak self] in
            guard let self, self.observationToken == token else { return }
            onChange()
            self.observe(track, onChange: onChange)
        }
    }

    func invalidate() {
        observationToken += 1
    }
}

@MainActor
final class TaskMenuActionButton: NSButton {
    var onPress: (() -> Void)?
    var onHoverChanged: ((Bool) -> Void)?
    /// Shows the pointing-hand cursor while the mouse is over the button.
    var usesPointingHandCursor = false {
        didSet {
            guard usesPointingHandCursor != oldValue else { return }
            updateTrackingAreas()
        }
    }
    private var hoverTrackingArea: NSTrackingArea?

    init(
        title: String = "",
        symbolName: String? = nil,
        pointSize: CGFloat = 13,
        weight: NSFont.Weight = .regular,
        accessibilityDescription: String? = nil,
        onPress: (() -> Void)? = nil
    ) {
        self.onPress = onPress
        super.init(frame: .zero)
        self.title = title
        self.target = self
        self.action = #selector(press)
        self.bezelStyle = .regularSquare
        self.isBordered = false
        self.translatesAutoresizingMaskIntoConstraints = false
        if let symbolName {
            self.image = TaskMenuAppKit.symbol(
                symbolName,
                pointSize: pointSize,
                weight: weight,
                accessibilityDescription: accessibilityDescription
            )
            self.imagePosition = title.isEmpty ? .imageOnly : .imageLeading
        }
        self.toolTip = accessibilityDescription
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func press() {
        onPress?()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTrackingArea {
            removeTrackingArea(hoverTrackingArea)
            self.hoverTrackingArea = nil
        }
        guard onHoverChanged != nil || usesPointingHandCursor else { return }
        var options: NSTrackingArea.Options = [.activeAlways, .mouseEnteredAndExited, .inVisibleRect]
        if usesPointingHandCursor {
            options.insert(.cursorUpdate)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: options,
            owner: self,
            userInfo: nil
        )
        hoverTrackingArea = area
        addTrackingArea(area)
    }

    override func cursorUpdate(with event: NSEvent) {
        guard usesPointingHandCursor, isEnabled else {
            super.cursorUpdate(with: event)
            return
        }
        NSCursor.pointingHand.set()
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        onHoverChanged?(true)
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        if usesPointingHandCursor {
            NSCursor.arrow.set()
        }
        onHoverChanged?(false)
    }
}

@MainActor
final class TaskMenuTextField: NSTextField, NSTextFieldDelegate {
    var onChange: ((String) -> Void)?
    var onCommit: ((String) -> Void)?
    var onEscape: (() -> Void)?
    var onEndEditing: (() -> Void)?

    init(placeholder: String) {
        super.init(frame: .zero)
        placeholderString = placeholder
        isBordered = false
        drawsBackground = false
        focusRingType = .none
        font = .systemFont(ofSize: NSFont.systemFontSize)
        delegate = self
        target = self
        action = #selector(commit)
        translatesAutoresizingMaskIntoConstraints = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func textDidChange(_ notification: Notification) {
        super.textDidChange(notification)
        onChange?(stringValue)
    }

    override func textDidEndEditing(_ notification: Notification) {
        super.textDidEndEditing(notification)
        onEndEditing?()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.cancelOperation(_:)), let onEscape {
            onEscape()
            return true
        }
        return false
    }

    @objc private func commit() {
        onCommit?(stringValue)
    }
}

@MainActor
class TaskMenuHoverView: NSView {
    var onHoverChanged: ((Bool) -> Void)?
    private var trackingArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
            self.trackingArea = nil
        }
        guard onHoverChanged != nil else { return }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.activeAlways, .mouseEnteredAndExited, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        trackingArea = area
        addTrackingArea(area)
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        onHoverChanged?(true)
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        onHoverChanged?(false)
    }
}

@MainActor
final class ClosureMenuItem: NSMenuItem {
    private let closure: () -> Void

    init(title: String, symbolName: String? = nil, action: @escaping () -> Void) {
        self.closure = action
        super.init(title: title, action: #selector(run), keyEquivalent: "")
        target = self
        if let symbolName {
            image = TaskMenuAppKit.symbol(symbolName, pointSize: 13)
        }
    }

    @available(*, unavailable)
    required init(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func run() {
        closure()
    }
}

/// The sign-out / disconnect alert shown while changes are unsynced:
/// Sync and Sign Out, Sign Out Anyway, or Cancel. Acts on the choice.
@MainActor
enum UnsyncedSignOutPrompt {
    /// Returns false when the user cancelled.
    @discardableResult
    static func run(appState: AppState, disconnecting: Bool) -> Bool {
        let content = PendingEditPresentation.signOutConfirmation(
            queuedCount: appState.unsentChangeCount,
            conflictCount: appState.pendingEditConflicts.count,
            action: disconnecting ? "Disconnect" : "Sign Out"
        )
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = content.messageText
        alert.informativeText = content.informativeText
        var choices: [Bool?] = []
        if let syncFirst = content.syncFirstTitle {
            alert.addButton(withTitle: syncFirst)
            choices.append(true)
        }
        alert.addButton(withTitle: content.discardTitle)
        choices.append(false)
        alert.addButton(withTitle: content.cancelTitle)
        choices.append(nil)

        NSApp.activate(ignoringOtherApps: true)
        let index = alert.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
        guard choices.indices.contains(index), let syncFirst = choices[index] else { return false }
        Task {
            if syncFirst {
                await appState.signOutAfterSync(disconnecting: disconnecting)
            } else if disconnecting {
                await appState.disconnectGoogleAccount()
            } else {
                appState.signOut()
            }
        }
        return true
    }
}

/// Account colors as AppKit draws them.
extension NSColor {
    /// `#RRGGBB`; nil for anything else.
    convenience init?(accountHex hex: String) {
        let digits = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard digits.count == 6, let value = UInt32(digits, radix: 16) else { return nil }
        self.init(
            srgbRed: CGFloat((value >> 16) & 0xFF) / 255,
            green: CGFloat((value >> 8) & 0xFF) / 255,
            blue: CGFloat(value & 0xFF) / 255,
            alpha: 1
        )
    }

    /// `#RRGGBB` in sRGB.
    var accountHex: String {
        let color = usingColorSpace(.sRGB) ?? self
        func byte(_ component: CGFloat) -> Int { Int((min(max(component, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(color.redComponent), byte(color.greenComponent), byte(color.blueComponent))
    }
}

enum AccountBadge {
    /// The account's icon tinted with its color. The image's accessibility
    /// description is the symbol name.
    static func icon(_ iconName: String?, colorHex: String?, pointSize: CGFloat = 12) -> NSImage? {
        let name = AccountIcon.resolved(iconName)
        let color = colorHex.flatMap { NSColor(accountHex: $0) } ?? .secondaryLabelColor
        let configuration = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .medium)
            .applying(NSImage.SymbolConfiguration(paletteColors: [color]))
        let image = NSImage(systemSymbolName: name, accessibilityDescription: name)?
            .withSymbolConfiguration(configuration)
        image?.accessibilityDescription = name
        return image
    }

    /// The icon beside the account's name.
    @MainActor
    static func imageView(of account: AccountSummary, pointSize: CGFloat) -> NSImageView {
        let view = NSImageView()
        view.image = icon(of: account, pointSize: pointSize)
        view.toolTip = account.displayName
        view.setAccessibilityElement(false)
        view.setContentHuggingPriority(.required, for: .horizontal)
        view.setContentCompressionResistancePriority(.required, for: .horizontal)
        return view
    }

    static func icon(of account: AccountSummary, pointSize: CGFloat = 11) -> NSImage? {
        icon(account.iconName, colorHex: account.colorHex, pointSize: pointSize)
    }

    /// The account's icon, then `name`, for a control whose own image is
    /// taken, such as a checkbox.
    static func title(_ name: String, of account: AccountSummary, font: NSFont) -> NSAttributedString {
        let title = NSMutableAttributedString()
        if let image = icon(of: account) {
            let attachment = NSTextAttachment()
            attachment.image = image
            attachment.bounds = NSRect(
                x: 0, y: (font.capHeight - image.size.height) / 2, width: image.size.width, height: image.size.height
            )
            title.append(NSAttributedString(attachment: attachment))
            title.append(NSAttributedString(string: " "))
        }
        title.append(NSAttributedString(string: name))
        title.addAttributes(
            [.font: font, .foregroundColor: NSColor.labelColor], range: NSRange(location: 0, length: title.length)
        )
        return title
    }

    /// A small filled circle in the account's color, for menus.
    static func dot(colorHex: String?, diameter: CGFloat = 8) -> NSImage? {
        guard let colorHex, let color = NSColor(accountHex: colorHex) else { return nil }
        let image = NSImage(size: NSSize(width: diameter, height: diameter), flipped: false) { rect in
            color.setFill()
            NSBezierPath(ovalIn: rect).fill()
            return true
        }
        image.accessibilityDescription = nil
        return image
    }
}

/// Lists grouped by account for a menu, so lists named alike ("My Tasks"
/// in every account) can be told apart: with lists of two or more
/// accounts, each group carries its account's header; with one, none.
enum AccountListGroups {
    struct Header: Equatable {
        /// The short name, else the email.
        let title: String
        let toolTip: String?
        let colorHex: String?
        let iconName: String?

        /// A disabled section header with the account's icon in its color.
        @MainActor
        func menuItem() -> NSMenuItem {
            let item = NSMenuItem.sectionHeader(title: title)
            item.isEnabled = false
            item.toolTip = toolTip
            item.image = AccountBadge.icon(iconName, colorHex: colorHex, pointSize: 11)
            item.alwaysShowsImage()
            return item
        }
    }

    struct Group: Equatable {
        let header: Header?
        let lists: [TaskList]
    }

    /// Groups in the order the lists come, each account once.
    static func groups(_ lists: [TaskList], accounts: [AccountSummary]) -> [Group] {
        var order: [String?] = []
        for list in lists where !order.contains(list.accountID) {
            order.append(list.accountID)
        }
        guard order.count > 1 else { return [Group(header: nil, lists: lists)] }
        return order.map { accountID in
            let account = accounts.first { $0.id == accountID }
            let header = Header(
                title: account?.displayName ?? "Google Account",
                toolTip: account?.shortName == nil ? nil : account?.email,
                colorHex: account?.colorHex,
                iconName: account?.iconName
            )
            return Group(header: header, lists: lists.filter { $0.accountID == accountID })
        }
    }

    /// "My Tasks · Work" when `lists` span accounts, else the list's title.
    static func title(of list: TaskList, among lists: [TaskList], accounts: [AccountSummary]) -> String {
        guard Set(lists.map(\.accountID)).count > 1,
              let account = accounts.first(where: { $0.id == list.accountID })
        else { return list.title }
        return "\(list.title) · \(account.displayName)"
    }
}

extension NSMenuItem {
    /// macOS 27 hides menu item images unless an item asks to keep its own.
    func alwaysShowsImage() {
        #if compiler(>=6.4)
        if #available(macOS 27.0, *) {
            preferredImageVisibility = .visible
        }
        #endif
    }
}
