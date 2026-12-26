import Adwaita
import Foundation

/// Refresh, which turns while tasks load, and Sort, tinted when the list is
/// not in its own order.
@MainActor
final class ListHeaderButtons {
    /// The shortest the spinner turns, so a quick load does not flicker.
    private static let shortestSpin = Duration.milliseconds(450)

    let refresh = Stack()
    let sort = Button(iconName: "view-sort-descending-symbolic").cssClass(.flat)
    private let spinner = GtkSpinner()
    private var isLoading = false
    private var stopping: Task<Void, Never>?

    init(onRefresh: @escaping @MainActor () -> Void, onSort: @escaping @MainActor (Widget) -> Void) {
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
        sort.setAccessibleLabel("Sort tasks")
        sort.onClicked { [weak sort] in
            if let sort { onSort(sort) }
        }
    }

    func show(isLoading: Bool, sortTitle: String, isReversed: Bool, isOwnOrder: Bool) {
        self.isLoading = isLoading
        if isLoading { spin() } else { stopUnlessLoading() }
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
