import Adwaita
import Foundation

/// A date of the open task: today, tomorrow, next week, a day from the
/// calendar, or none.
@MainActor
final class DateButton {
    enum Style {
        /// The date, or "Set".
        case value
        /// A calendar until there is a date.
        case icon
    }

    let widget = Button().cssClass(.flat)
    private let name: String
    private let style: Style
    private let label = Label("").halign(.start)
    private let onChange: @MainActor () -> Void
    /// The day the calendar opens on when there is no date yet.
    var firstDate: () -> Date = { Date() }

    var date: Date? {
        didSet { showDate() }
    }

    init(name: String, style: Style, onChange: @escaping @MainActor () -> Void) {
        self.name = name
        self.style = style
        self.onChange = onChange
        widget.child = label
        label.ellipsize = .end
        widget.onClicked { [weak self] in self?.open() }
        showDate()
    }

    private func showDate() {
        let value = date.map { DateFormatting.relativeString(from: $0) }
        label.text = value ?? "Set"
        widget.setAccessibleLabel("\(name): \(value ?? "none")")
        if style == .icon {
            widget.child = value == nil ? Image(icon: .custom("x-office-calendar-symbolic")) : label
            widget.tooltipText = value == nil ? "Scheduled date" : "Change the scheduled date"
        }
        label.removeCSSClass(.dimLabel)
        if date == nil { label.addCSSClass(.dimLabel) }
    }

    private func open() {
        let popover = Popover()
        popover.onClosed { [weak popover] in
            Task { @MainActor in
                popover?.unparent()
                OpenPopovers.shared.remove(popover)
            }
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
        let shownDate: @MainActor () -> Date? = { [weak calendar] in
            guard let calendar else { return nil }
            return Foundation.Calendar.current.date(
                from: DateComponents(year: calendar.year, month: calendar.month, day: calendar.day)
            )
        }
        calendar.onDaySelected { pick(shownDate()) }
        // A click on the day that is already marked tells nothing, so after a
        // change of month that day has a button.
        let use = Button(label: "").cssClass(.flat)
        use.onClicked { pick(shownDate()) }
        let offerShownDate: @MainActor () -> Void = { [weak self, weak use] in
            guard let use, let shown = shownDate() else { return }
            use.label = "Use \(DateFormatting.relativeString(from: shown))"
            use.visible = self?.date.map { !Foundation.Calendar.current.isDate($0, inSameDayAs: shown) } ?? true
        }
        calendar.onNextMonth(offerShownDate)
        calendar.onPrevMonth(offerShownDate)
        calendar.onNextYear(offerShownDate)
        calendar.onPrevYear(offerShownDate)
        offerShownDate()
        box.append(calendar)
        box.append(use)
        if date != nil {
            let none = Button(label: "No Date").cssClass(.flat)
            none.onClicked { pick(nil) }
            box.append(none)
        }
        popover.child = box
        _ = popover.present(from: widget)
        OpenPopovers.shared.add(popover)
    }
}
