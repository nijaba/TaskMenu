import AppKit

/// Settings > Accounts with two or more accounts: one row per account, in
/// the user's order, reordered by dragging a row. The rows themselves are
/// built by `SettingsViewController` so they match its other setting rows.
@MainActor
final class SettingsAccountsListView: NSView, NSTableViewDataSource, NSTableViewDelegate {
    /// Email, "Default" and the color and short name under them.
    static let rowHeight: CGFloat = 70
    private static let dragType = NSPasteboard.PasteboardType("dev.crazytan.TaskMenu.account-row")

    private let accounts: [AccountSummary]
    private let makeRow: (AccountSummary) -> NSView
    private let onMove: (String, Int) -> Void
    private let tableView = NSTableView()

    init(
        accounts: [AccountSummary],
        makeRow: @escaping (AccountSummary) -> NSView,
        onMove: @escaping (String, Int) -> Void
    ) {
        self.accounts = accounts
        self.makeRow = makeRow
        self.onMove = onMove
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("account"))
        column.resizingMask = .autoresizingMask
        tableView.addTableColumn(column)
        tableView.headerView = nil
        tableView.rowHeight = Self.rowHeight
        tableView.intercellSpacing = .zero
        tableView.backgroundColor = .clear
        tableView.style = .plain
        tableView.selectionHighlightStyle = .none
        tableView.gridStyleMask = .solidHorizontalGridLineMask
        tableView.gridColor = .separatorColor
        tableView.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        tableView.dataSource = self
        tableView.delegate = self
        tableView.registerForDraggedTypes([Self.dragType])
        tableView.setDraggingSourceOperationMask(.move, forLocal: true)
        tableView.draggingDestinationFeedbackStyle = .gap
        tableView.setAccessibilityLabel("Google accounts")

        // A table lays out inside a clip view; the scroll view never scrolls
        // because it is exactly as tall as its rows.
        let scrollView = NSScrollView()
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = false
        scrollView.hasHorizontalScroller = false
        scrollView.verticalScrollElasticity = .none
        scrollView.documentView = tableView
        addSubview(scrollView)
        TaskMenuAppKit.pin(scrollView, to: self)
        heightAnchor.constraint(equalToConstant: Self.rowHeight * CGFloat(accounts.count)).isActive = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func numberOfRows(in tableView: NSTableView) -> Int {
        accounts.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let cell = NSTableCellView()
        let content = makeRow(accounts[row])
        cell.addSubview(content)
        TaskMenuAppKit.pin(content, to: cell)
        return cell
    }

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> (any NSPasteboardWriting)? {
        let item = NSPasteboardItem()
        item.setString(accounts[row].id, forType: Self.dragType)
        return item
    }

    func tableView(
        _ tableView: NSTableView,
        validateDrop info: any NSDraggingInfo,
        proposedRow row: Int,
        proposedDropOperation dropOperation: NSTableView.DropOperation
    ) -> NSDragOperation {
        guard info.draggingSource as? NSTableView === tableView else { return [] }
        if dropOperation == .on {
            tableView.setDropRow(row, dropOperation: .above)
        }
        return .move
    }

    func tableView(
        _ tableView: NSTableView,
        acceptDrop info: any NSDraggingInfo,
        row: Int,
        dropOperation: NSTableView.DropOperation
    ) -> Bool {
        guard let accountID = info.draggingPasteboard.pasteboardItems?.first?.string(forType: Self.dragType),
              let from = accounts.firstIndex(where: { $0.id == accountID })
        else { return false }
        let target = SettingsAccountsListView.destinationIndex(from: from, droppedAboveRow: row)
        guard target != from else { return false }
        onMove(accountID, target)
        return true
    }

    /// The index a row dragged from `from` lands at when dropped above
    /// `row`: rows below the dragged one shift up once it leaves.
    nonisolated static func destinationIndex(from: Int, droppedAboveRow row: Int) -> Int {
        row > from ? row - 1 : row
    }
}

/// A small "…" pull-down whose items run closures.
@MainActor
final class SettingsActionsMenuButton: NSPopUpButton {
    struct Action {
        let title: String
        var isEnabled = true
        var isDestructive = false
        let perform: () -> Void
    }

    private var actions: [Action?] = []

    /// `nil` entries are separators.
    init(accessibilityLabel: String, actions: [Action?]) {
        super.init(frame: .zero, pullsDown: true)
        self.actions = actions
        translatesAutoresizingMaskIntoConstraints = false
        isBordered = false
        controlSize = .small
        setContentHuggingPriority(.required, for: .horizontal)
        setAccessibilityLabel(accessibilityLabel)
        toolTip = accessibilityLabel

        let menu = NSMenu()
        menu.autoenablesItems = false
        // A pull-down shows its first item as the button's face.
        let face = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        face.image = TaskMenuAppKit.symbol("ellipsis.circle", pointSize: 14)
        menu.addItem(face)
        for (index, action) in actions.enumerated() {
            guard let action else {
                menu.addItem(.separator())
                continue
            }
            let item = NSMenuItem(title: action.title, action: #selector(choose(_:)), keyEquivalent: "")
            item.target = self
            item.tag = index
            item.isEnabled = action.isEnabled
            if action.isDestructive {
                item.attributedTitle = NSAttributedString(
                    string: action.title,
                    attributes: [.foregroundColor: NSColor.systemRed]
                )
            }
            menu.addItem(item)
        }
        self.menu = menu
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func choose(_ sender: NSMenuItem) {
        guard actions.indices.contains(sender.tag), let action = actions[sender.tag] else { return }
        action.perform()
    }
}

/// Settings > Accounts: the account's icon, which opens a grid of presets.
@MainActor
final class AccountIconButton: NSButton {
    let iconName: String
    private let colorHex: String?
    private let onChoose: (String) -> Void
    private var popover: NSPopover?

    init(iconName: String, colorHex: String?, onChoose: @escaping (String) -> Void) {
        self.iconName = iconName
        self.colorHex = colorHex
        self.onChoose = onChoose
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        isBordered = false
        bezelStyle = .regularSquare
        imagePosition = .imageOnly
        image = AccountBadge.icon(iconName, colorHex: colorHex, pointSize: 13)
        toolTip = "Account icon"
        setAccessibilityLabel("Account icon")
        target = self
        action = #selector(showGrid(_:))
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 22),
            heightAnchor.constraint(equalToConstant: 18)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func makePresetGrid() -> AccountIconGridViewController {
        let grid = AccountIconGridViewController(selected: iconName, colorHex: colorHex) { [weak self] name in
            self?.popover?.close()
            self?.onChoose(name)
        }
        grid.loadViewIfNeeded()
        return grid
    }

    @objc private func showGrid(_ sender: Any?) {
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = makePresetGrid()
        self.popover = popover
        popover.show(relativeTo: bounds, of: self, preferredEdge: .maxY)
    }
}

/// The 12 presets in a 6×2 grid, in a popover.
@MainActor
final class AccountIconGridViewController: NSViewController {
    private(set) var presetButtons: [NSButton] = []
    private let selected: String
    private let colorHex: String?
    private let onChoose: (String) -> Void

    init(selected: String, colorHex: String?, onChoose: @escaping (String) -> Void) {
        self.selected = selected
        self.colorHex = colorHex
        self.onChoose = onChoose
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        let rows = stride(from: 0, to: AccountIcon.presets.count, by: 6).map { start in
            Array(AccountIcon.presets[start..<min(start + 6, AccountIcon.presets.count)])
        }
        presetButtons = []
        let grid = NSGridView(views: rows.map { names in
            names.map { name -> NSView in
                let button = NSButton()
                button.bezelStyle = .regularSquare
                button.setButtonType(.pushOnPushOff)
                button.isBordered = name == selected
                button.state = name == selected ? .on : .off
                button.image = AccountBadge.icon(name, colorHex: colorHex, pointSize: 16)
                button.imagePosition = .imageOnly
                button.identifier = NSUserInterfaceItemIdentifier(name)
                button.setAccessibilityLabel(name)
                button.toolTip = name
                button.target = self
                button.action = #selector(choose(_:))
                button.translatesAutoresizingMaskIntoConstraints = false
                button.widthAnchor.constraint(equalToConstant: 30).isActive = true
                button.heightAnchor.constraint(equalToConstant: 28).isActive = true
                presetButtons.append(button)
                return button
            }
        })
        grid.rowSpacing = 4
        grid.columnSpacing = 4
        grid.translatesAutoresizingMaskIntoConstraints = false
        let container = NSView()
        container.addSubview(grid)
        TaskMenuAppKit.pin(grid, to: container, insets: NSEdgeInsets(top: 10, left: 10, bottom: 10, right: 10))
        view = container
    }

    @objc private func choose(_ sender: NSButton) {
        guard let name = sender.identifier?.rawValue else { return }
        onChoose(name)
    }
}
