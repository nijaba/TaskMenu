import Adwaita
import Foundation

/// Refresh, which turns while tasks load, the panel's button for two lists, and
/// Sort, tinted when the list is not in its own order.
@MainActor
final class ListHeaderButtons {
    /// The shortest the spinner turns, so a quick load does not flicker.
    private static let shortestSpin = Duration.milliseconds(450)

    let refresh = Stack()
    let twoLists = Button(iconName: "view-dual-symbolic").cssClass(.flat)
    let sort = Button(iconName: "view-sort-descending-symbolic").cssClass(.flat)
    /// For the panel: keeps it open.
    let pin = Button(iconName: "view-pin-symbolic").cssClass(.flat)
    private let spinner = GtkSpinner()
    private var isLoading = false
    private var stopping: Task<Void, Never>?

    init(
        onRefresh: @escaping @MainActor () -> Void, onTwoLists: @escaping @MainActor () -> Void,
        onSort: @escaping @MainActor (Widget) -> Void, onPin: @escaping @MainActor () -> Void
    ) {
        let button = Button(iconName: "view-refresh-symbolic").cssClass(.flat)
        button.tooltipText = "Refresh (Ctrl+R)"
        button.setAccessibleLabel("Refresh tasks")
        button.onClicked { [weak self] in
            self?.spin()
            onRefresh()
            self?.stopUnlessLoading()
        }
        spinner.setAccessibleLabel("Refreshing tasks")
        _ = spinner.halign(.center).valign(.center)
        refresh.addNamed(button, name: "button")
        refresh.addNamed(spinner, name: "spinner")
        twoLists.setAccessibleLabel("Two lists side by side")
        twoLists.onClicked(onTwoLists)
        sort.setAccessibleLabel("Sort tasks")
        sort.onClicked { [weak sort] in
            if let sort { onSort(sort) }
        }
        pin.setAccessibleLabel("Keep open")
        pin.onClicked(onPin)
    }

    func show(hasTwoLists: Bool, isPinned: Bool, isLoading: Bool, sortTitle: String, isReversed: Bool, isOwnOrder: Bool) {
        self.isLoading = isLoading
        if isLoading { spin() } else { stopUnlessLoading() }
        twoLists.tooltipText = hasTwoLists ? "Show one list" : "Show two lists side by side"
        twoLists.setClass("accent", hasTwoLists)
        pin.tooltipText = isPinned ? "Close when you click elsewhere" : "Keep open"
        pin.setClass("accent", isPinned)
        // A view's own order is called "By list" already.
        let order = sortTitle.hasPrefix("By ") ? sortTitle.lowercased() : "by \(sortTitle)"
        sort.tooltipText = "Sorted \(order)\(isReversed ? ", reversed" : "")"
        sort.setClass("accent", !isOwnOrder)
    }

    private func spin() {
        stopping?.cancel()
        stopping = nil
        spinner.start()
        refresh.visibleChildName = "spinner"
    }

    private func stopUnlessLoading() {
        guard stopping == nil, spinner.spinning else { return }
        stopping = Task { [weak self] in
            try? await Task.sleep(for: Self.shortestSpin)
            guard let self, !Task.isCancelled else { return }
            stopping = nil
            guard !isLoading else { return }
            spinner.stop()
            refresh.visibleChildName = "button"
        }
    }
}
