import Adwaita
import Foundation

/// A date of the open task: today, tomorrow, next week, a day from the
/// calendar, or none.
@MainActor
final class DateButton {
    let widget = Button().cssClass(.flat)
    private let name: String
    private let label = Label("").halign(.start)
    private let onChange: @MainActor () -> Void
    /// The day the calendar opens on when there is no date yet.
    var firstDate: () -> Date = { Date() }

    var date: Date? {
        didSet { showDate() }
    }

    init(name: String, onChange: @escaping @MainActor () -> Void) {
        self.name = name
        self.onChange = onChange
        widget.child = label
        label.ellipsize = .end
        widget.onClicked { [weak self] in self?.open() }
        showDate()
    }

    private func showDate() {
        label.text = date.map { "\(name): \(DateFormatting.relativeString(from: $0))" } ?? "\(name): none"
        label.removeCSSClass(.dimLabel)
        if date == nil { label.addCSSClass(.dimLabel) }
    }

    private func open() {
        let popover = Popover()
        popover.onClosed { [weak popover] in
            Task { @MainActor in popover?.unparent() }
        }
        let pick: @MainActor (Date?) -> Void = { [weak self, weak popover] date in
            popover?.popdown()
            self?.date = date
            self?.onChange()
        }
        let box = Box(orientation: .vertical, spacing: 4)
        let quick = Box(orientation: .horizontal, spacing: 4)
        for choice in DueDateChoice.allCases {
            let button = Button(label: choice.title).cssClass(.flat)
            button.onClicked { pick(choice.date()) }
            quick.append(button)
        }
        box.append(quick)

        let calendar = Adwaita.Calendar()
        let shown = Foundation.Calendar.current.dateComponents([.year, .month, .day], from: date ?? firstDate())
        if let year = shown.year, let month = shown.month, let day = shown.day {
            _ = calendar.setDate(year: year, month: month, day: day)
        }
        calendar.onDaySelected { [weak calendar] in
            guard let calendar else { return }
            let day = DateComponents(year: calendar.year, month: calendar.month, day: calendar.day)
            pick(Foundation.Calendar.current.date(from: day))
        }
        box.append(calendar)
        if date != nil {
            let none = Button(label: "No \(name)").cssClass(.flat)
            none.onClicked { pick(nil) }
            box.append(none)
        }
        popover.child = box
        _ = popover.present(from: widget)
    }
}
