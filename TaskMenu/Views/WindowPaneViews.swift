import AppKit

/// The pasteboard type of a pane dragged by its header: its pane id.
extension NSPasteboard.PasteboardType {
    static let taskMenuWindowPane = NSPasteboard.PasteboardType("dev.nijaba.TaskMenu.window-pane")
}

/// One split of the window's pane layout. Its children keep the shares
/// stored in `WindowPaneLayout` as the window resizes; dragging a divider
/// changes the shares, reported once the drag ends.
@MainActor
final class WindowPaneSplitView: NSSplitView, NSSplitViewDelegate {
    /// Each child's share, in order.
    private(set) var fractions: [CGFloat]
    /// Each child's least length along the split, so neither a drag nor a
    /// small share squeezes a pane under its minimum.
    private let minimumLengths: [CGFloat]
    /// A divider drag ended with these shares.
    var onFractionsChanged: (([CGFloat]) -> Void)?

    init(axis: WindowPaneAxis, fractions: [CGFloat], minimumLengths: [CGFloat]) {
        self.fractions = fractions
        self.minimumLengths = minimumLengths
        super.init(frame: .zero)
        isVertical = axis == .horizontal
        dividerStyle = .thin
        delegate = self
        identifier = NSUserInterfaceItemIdentifier("windowPaneSplit")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private var length: CGFloat { isVertical ? bounds.width : bounds.height }

    /// Lays the children out by their shares, none under its minimum while
    /// there is room for all of them; the last takes what rounding leaves.
    override func resizeSubviews(withOldSize oldSize: NSSize) {
        applyFractions()
    }

    func applyFractions() {
        let children = arrangedSubviews
        guard !children.isEmpty else { return }
        let available = max(length - dividerThickness * CGFloat(children.count - 1), 0)
        let shares = children.indices.map { fractions.indices.contains($0) ? fractions[$0] : 1 / CGFloat(children.count) }
        let lengths = Self.lengths(of: available, shares: shares, minimums: children.indices.map(minimumLength(at:)))
        var offset: CGFloat = 0
        for (index, child) in children.enumerated() {
            let size = index == children.count - 1
                ? max(length - offset, 0)
                : lengths[index].rounded()
            child.frame = isVertical
                ? NSRect(x: offset, y: 0, width: size, height: bounds.height)
                : NSRect(x: 0, y: offset, width: bounds.width, height: size)
            offset += size + dividerThickness
        }
    }

    /// `available` divided by `shares`. A child whose share is under its
    /// minimum gets the minimum and the others share the rest, unless the
    /// minimums don't fit together.
    static func lengths(of available: CGFloat, shares: [CGFloat], minimums: [CGFloat]) -> [CGFloat] {
        var atMinimum: Set<Int> = []
        while true {
            let others = shares.indices.filter { !atMinimum.contains($0) }
            let room = available - atMinimum.reduce(0) { $0 + minimums[$1] }
            let total = others.reduce(0) { $0 + shares[$1] }
            let small = others.filter { room * shares[$0] / total < minimums[$0] }
            if small.isEmpty {
                return shares.indices.map { atMinimum.contains($0) ? minimums[$0] : room * shares[$0] / total }
            }
            atMinimum.formUnion(small)
            if minimums.reduce(0, +) > available { return shares.map { available * $0 } }
            if atMinimum.count == shares.count { return minimums }
        }
    }

    /// `NSSplitView` tracks a divider drag inside `mouseDown`, so the new
    /// shares are read once it returns.
    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        let lengths = arrangedSubviews.map { isVertical ? $0.frame.width : $0.frame.height }
        let total = lengths.reduce(0, +)
        guard total > 0 else { return }
        let updated = lengths.map { $0 / total }
        guard updated != fractions else { return }
        fractions = updated
        onFractionsChanged?(updated)
    }

    // MARK: NSSplitViewDelegate

    func splitView(
        _ splitView: NSSplitView,
        constrainMinCoordinate proposedMinimumPosition: CGFloat,
        ofSubviewAt dividerIndex: Int
    ) -> CGFloat {
        let leading = arrangedSubviews[dividerIndex]
        let origin = isVertical ? leading.frame.minX : leading.frame.minY
        return max(proposedMinimumPosition, origin + minimumLength(at: dividerIndex))
    }

    func splitView(
        _ splitView: NSSplitView,
        constrainMaxCoordinate proposedMaximumPosition: CGFloat,
        ofSubviewAt dividerIndex: Int
    ) -> CGFloat {
        guard arrangedSubviews.indices.contains(dividerIndex + 1) else { return proposedMaximumPosition }
        let trailing = arrangedSubviews[dividerIndex + 1]
        let end = isVertical ? trailing.frame.maxX : trailing.frame.maxY
        return min(proposedMaximumPosition, end - minimumLength(at: dividerIndex + 1) - dividerThickness)
    }

    func splitView(_ splitView: NSSplitView, canCollapseSubview subview: NSView) -> Bool {
        false
    }

    private func minimumLength(at index: Int) -> CGFloat {
        minimumLengths.indices.contains(index) ? minimumLengths[index] : 0
    }
}

/// Holds one pane of the window's layout: its controller's view, a thin
/// accent line while it is the active list pane, and the drop target for a
/// pane dragged onto one of its edges.
@MainActor
final class WindowPaneLeafView: NSView {
    let paneID: TaskListPaneID
    /// A pane was dropped on this one's edge: (dropped pane, edge).
    var onDockPane: ((TaskListPaneID, WindowPaneDirection) -> Void)?
    /// The width changed (notes preview lines follow it).
    var onWidthChange: ((CGFloat) -> Void)?

    private let activeMarker = NSView()
    private let dropHighlight = NSView()
    private var lastReportedWidth: CGFloat = -1

    var isActive = false {
        didSet { activeMarker.isHidden = !isActive }
    }

    init(paneID: TaskListPaneID, content: NSView) {
        self.paneID = paneID
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier("windowPane.\(paneID.rawValue)")
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        TaskMenuAppKit.pin(content, to: self)

        activeMarker.wantsLayer = true
        activeMarker.layer?.backgroundColor = NSColor.controlAccentColor.cgColor
        activeMarker.translatesAutoresizingMaskIntoConstraints = false
        activeMarker.isHidden = true
        activeMarker.identifier = NSUserInterfaceItemIdentifier("activePaneMarker")
        addSubview(activeMarker)
        NSLayoutConstraint.activate([
            activeMarker.topAnchor.constraint(equalTo: topAnchor),
            activeMarker.leadingAnchor.constraint(equalTo: leadingAnchor),
            activeMarker.trailingAnchor.constraint(equalTo: trailingAnchor),
            activeMarker.heightAnchor.constraint(equalToConstant: 2)
        ])

        dropHighlight.wantsLayer = true
        dropHighlight.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.22).cgColor
        dropHighlight.layer?.borderColor = NSColor.controlAccentColor.cgColor
        dropHighlight.layer?.borderWidth = 2
        dropHighlight.isHidden = true
        addSubview(dropHighlight)

        registerForDraggedTypes([.taskMenuWindowPane])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        if abs(bounds.width - lastReportedWidth) > 0.5 {
            lastReportedWidth = bounds.width
            // Not inside this layout pass: the list re-renders its rows.
            let width = bounds.width
            DispatchQueue.main.async { [weak self] in
                self?.onWidthChange?(width)
            }
        }
    }

    /// The edge a drop at `point` (in this view) docks to: the closest one,
    /// measured as a share of the pane's size so tall and wide panes behave
    /// alike.
    static func dockEdge(for point: NSPoint, in bounds: NSRect) -> WindowPaneDirection {
        guard bounds.width > 0, bounds.height > 0 else { return .right }
        let x = (point.x - bounds.minX) / bounds.width
        let y = (point.y - bounds.minY) / bounds.height
        // Unflipped view: y grows upward, so the top edge is y = 1.
        let distances: [(WindowPaneDirection, CGFloat)] = [
            (.left, x), (.right, 1 - x), (.down, y), (.up, 1 - y)
        ]
        return distances.min { $0.1 < $1.1 }?.0 ?? .right
    }

    private func highlightFrame(for edge: WindowPaneDirection) -> NSRect {
        let bounds = self.bounds
        switch edge {
        case .left: return NSRect(x: 0, y: 0, width: bounds.width / 2, height: bounds.height)
        case .right: return NSRect(x: bounds.width / 2, y: 0, width: bounds.width / 2, height: bounds.height)
        case .up: return NSRect(x: 0, y: bounds.height / 2, width: bounds.width, height: bounds.height / 2)
        case .down: return NSRect(x: 0, y: 0, width: bounds.width, height: bounds.height / 2)
        }
    }

    private func draggedPaneID(_ sender: NSDraggingInfo) -> TaskListPaneID? {
        guard let raw = sender.draggingPasteboard.string(forType: .taskMenuWindowPane) else { return nil }
        let id = TaskListPaneID(rawValue: raw)
        return id == paneID ? nil : id
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        draggingUpdated(sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard draggedPaneID(sender) != nil else {
            dropHighlight.isHidden = true
            return []
        }
        let edge = Self.dockEdge(for: convert(sender.draggingLocation, from: nil), in: bounds)
        dropHighlight.frame = highlightFrame(for: edge)
        dropHighlight.isHidden = false
        return .move
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        dropHighlight.isHidden = true
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        dropHighlight.isHidden = true
        guard let dragged = draggedPaneID(sender) else { return false }
        let edge = Self.dockEdge(for: convert(sender.draggingLocation, from: nil), in: bounds)
        // After the drag session ends: docking rebuilds the panes, this view too.
        let onDockPane = onDockPane
        DispatchQueue.main.async {
            onDockPane?(dragged, edge)
        }
        return true
    }
}

/// Starts dragging a pane from its header: an image of the pane under the
/// pointer, carrying the pane's id.
@MainActor
final class WindowPaneDragSource: NSObject, NSDraggingSource {
    static let shared = WindowPaneDragSource()

    func draggingSession(
        _ session: NSDraggingSession,
        sourceOperationMaskFor context: NSDraggingContext
    ) -> NSDragOperation {
        context == .withinApplication ? .move : []
    }

    static func beginDrag(of paneID: TaskListPaneID, paneView: NSView, event: NSEvent) {
        let item = NSPasteboardItem()
        item.setString(paneID.rawValue, forType: .taskMenuWindowPane)
        let draggingItem = NSDraggingItem(pasteboardWriter: item)
        let bounds = paneView.bounds
        let image = NSImage(size: bounds.size)
        if let rep = paneView.bitmapImageRepForCachingDisplay(in: bounds) {
            paneView.cacheDisplay(in: bounds, to: rep)
            image.addRepresentation(rep)
        }
        // A smaller ghost of the pane, centered on the pointer.
        let scale: CGFloat = min(1, 220 / max(bounds.width, 1))
        let size = NSSize(width: bounds.width * scale, height: bounds.height * scale)
        let pointer = paneView.convert(event.locationInWindow, from: nil)
        draggingItem.setDraggingFrame(
            NSRect(x: pointer.x - size.width / 2, y: pointer.y - size.height / 2, width: size.width, height: size.height),
            contents: image
        )
        let session = paneView.beginDraggingSession(with: [draggingItem], event: event, source: shared)
        session.animatesToStartingPositionsOnCancelOrFail = true
    }
}

/// The editor pane: a header with its own "…" menu, then the editor for
/// the task selected in the list pane used last, or a placeholder.
@MainActor
final class WindowEditorPaneViewController: NSViewController {
    private let appState: AppState
    /// The pane commands for the header's "…" menu.
    var paneMenuItems: (() -> [NSMenuItem])?
    var onOpenSettings: (() -> Void)?
    /// A drag started on the header.
    var onBeginPaneDrag: ((NSEvent) -> Void)?
    var textScale: CGFloat = 1 {
        didSet { detail?.textScale = textScale }
    }

    private(set) var detail: TaskDetailAppKitViewController?
    /// The list pane the shown editor's task came from.
    private var detailPaneID: TaskListPaneID?
    /// The list pane whose selection the editor shows.
    private(set) weak var source: TaskListAppKitViewController?
    private let header = WindowEditorPaneHeaderView()
    private let body = NSView()
    private let placeholder = NSStackView()
    private let placeholderLabel = TaskMenuAppKit.label(
        "No task selected",
        font: .systemFont(ofSize: 13),
        color: .tertiaryLabelColor
    )

    init(appState: AppState) {
        self.appState = appState
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    var taskID: String? { detail?.taskID }

    override func loadView() {
        let container = NSView()
        container.identifier = NSUserInterfaceItemIdentifier("editorPane")
        container.translatesAutoresizingMaskIntoConstraints = false
        view = container

        header.translatesAutoresizingMaskIntoConstraints = false
        header.onShowMenu = { [weak self] button in
            self?.showMenu(from: button)
        }
        header.onBeginDrag = { [weak self] event in
            self?.onBeginPaneDrag?(event)
        }
        let separator = TaskMenuAppKit.separator()
        body.translatesAutoresizingMaskIntoConstraints = false
        for subview in [header, separator, body] {
            container.addSubview(subview)
        }
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: container.topAnchor),
            header.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            header.heightAnchor.constraint(equalToConstant: 41),
            separator.topAnchor.constraint(equalTo: header.bottomAnchor),
            separator.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            body.topAnchor.constraint(equalTo: separator.bottomAnchor),
            body.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            body.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            body.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])

        placeholder.identifier = NSUserInterfaceItemIdentifier("editorPlaceholder")
        placeholder.orientation = .vertical
        placeholder.alignment = .centerX
        placeholder.spacing = 6
        placeholder.translatesAutoresizingMaskIntoConstraints = false
        let icon = NSImageView(image: TaskMenuAppKit.symbol("square.and.pencil", pointSize: 22) ?? NSImage())
        icon.contentTintColor = .tertiaryLabelColor
        placeholder.addArrangedSubview(icon)
        placeholder.addArrangedSubview(placeholderLabel)
        body.addSubview(placeholder)
        NSLayoutConstraint.activate([
            placeholder.centerXAnchor.constraint(equalTo: body.centerXAnchor),
            placeholder.centerYAnchor.constraint(equalTo: body.centerYAnchor)
        ])
    }

    /// One selected task gets the editor; none or several the placeholder.
    /// A different task (or list pane) saves the one being edited first.
    func show(_ tasks: [TaskItem], from list: TaskListAppKitViewController) {
        loadViewIfNeeded()
        source = list
        if tasks.isEmpty, let detail, detailPaneID == list.paneID, list.outlivesRow(detail) { return }
        if tasks.count == 1, let task = tasks.first {
            if detail?.taskID == task.id, detailPaneID == list.paneID { return }
            removeDetail(saving: true)
            weak var opened: TaskDetailAppKitViewController?
            let detail = TaskDetailAppKitViewController(
                appState: appState, pane: list.taskListPane, task: task, alerts: list.alerts
            ) { [weak self, weak list] in
                // A late save must not close, unsaved, the task opened since.
                guard let self, let opened, self.detail === opened else { return }
                // ×, Delete or a move: already saved.
                removeDetail(saving: false)
                list?.clearSelectionAfterEditorClosed()
            }
            opened = detail
            detail.standsBesideList = true
            detail.fillsAvailableSpace = true
            detail.hostsHeaderElsewhere = true
            detail.textScale = textScale
            detail.titleField.maximumLines = 5
            addChild(detail)
            detail.view.translatesAutoresizingMaskIntoConstraints = false
            body.addSubview(detail.view)
            TaskMenuAppKit.pin(detail.view, to: body)
            // ×, View / Edit and the formatting buttons go in the pane's
            // own header row, in place of "Editor" (#42).
            header.setEditorControls(detail.headerView)
            self.detail = detail
            detailPaneID = list.paneID
            placeholder.isHidden = true
        } else {
            removeDetail(saving: true)
            placeholderLabel.stringValue = tasks.isEmpty ? "No task selected" : "\(tasks.count) tasks selected"
            placeholder.isHidden = false
        }
    }

    var openTaskID: String? { detail?.taskID }

    func focusTitleField() {
        detail?.focusTitleField()
    }

    /// Saves typed changes before the pane goes away.
    func saveIfEdited() {
        detail?.saveIfEdited()
    }

    /// Saves and closes the open task, before its list pane changes list.
    func closeEditor() {
        removeDetail(saving: true)
    }

    private func removeDetail(saving: Bool) {
        guard let detail else { return }
        if saving { detail.saveIfEdited() }
        detail.view.removeFromSuperview()
        detail.removeFromParent()
        header.setEditorControls(nil)
        self.detail = nil
        detailPaneID = nil
        placeholder.isHidden = false
    }

    /// The same menu as a list's. Internal so tests can read it.
    func overflowMenu() -> NSMenu {
        var app = PaneMenu.App(
            isDemoMode: appState.isDemoMode,
            onOpenSettings: { [weak self] in self?.onOpenSettings?() },
            onSignOut: { [appState] in PaneMenu.signOut(appState) }
        )
        #if DEBUG
        app.isForcingOffline = appState.forcesOffline
        app.onToggleForceOffline = { [appState] in appState.forcesOffline.toggle() }
        #endif
        return PaneMenu.menu(
            extras: [TextSizeMenu.item(appState: appState)] + (paneMenuItems?() ?? []),
            app: app
        )
    }

    private func showMenu(from button: NSView) {
        let menu = overflowMenu()
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 4), in: button)
    }
}

/// The editor pane's header: "Editor" and a "…" button. A drag on its empty
/// space picks the pane up.
@MainActor
final class WindowEditorPaneHeaderView: NSView {
    var onShowMenu: ((NSView) -> Void)?
    var onBeginDrag: ((NSEvent) -> Void)?
    private var dragStart: NSPoint?
    private let moreButton = TaskMenuActionButton(
        symbolName: "ellipsis",
        pointSize: 15,
        weight: .semibold,
        accessibilityDescription: "Editor pane actions"
    )

    private let title = TaskMenuAppKit.label("Editor", font: .systemFont(ofSize: 14, weight: .semibold))
    /// The shown editor's header controls, between the pane's left edge and
    /// "…"; "Editor" shows while there are none.
    private(set) var editorControls: NSView?

    func setEditorControls(_ controls: NSView?) {
        editorControls?.removeFromSuperview()
        editorControls = controls
        title.isHidden = controls != nil
        guard let controls else { return }
        controls.translatesAutoresizingMaskIntoConstraints = false
        addSubview(controls)
        NSLayoutConstraint.activate([
            controls.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            controls.trailingAnchor.constraint(equalTo: moreButton.leadingAnchor, constant: -2),
            controls.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        let stack = NSStackView(views: [title, TaskMenuAppKit.spacer(), moreButton])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        addSubview(stack)
        TaskMenuAppKit.pin(stack, to: self, insets: NSEdgeInsets(top: 8, left: 12, bottom: 8, right: 10))
        moreButton.contentTintColor = .secondaryLabelColor
        moreButton.onPress = { [weak self] in
            guard let self else { return }
            self.onShowMenu?(self.moreButton)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func mouseDown(with event: NSEvent) {
        dragStart = event.locationInWindow
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = dragStart else { return }
        let location = event.locationInWindow
        guard abs(location.x - start.x) > 4 || abs(location.y - start.y) > 4 else { return }
        dragStart = nil
        onBeginDrag?(event)
    }

    override func mouseUp(with event: NSEvent) {
        dragStart = nil
    }
}
