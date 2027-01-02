import Adwaita
import CAdwaita

/// The one-time thank-you card between the tasks and the field for a new one,
/// as on the Mac. `SupportCard` decides when it shows.
@MainActor
final class SupportCardView {
    static let styles = ".support-heart { font-size: 28px; color: #ec4899; }"

    let widget = Box(orientation: .vertical)
    private let buttons = Box(orientation: .horizontal, spacing: 8)
    var isNarrow = false {
        didSet {
            gtk_orientable_set_orientation(
                OpaquePointer(buttons.widgetPointer), isNarrow ? GTK_ORIENTATION_VERTICAL : GTK_ORIENTATION_HORIZONTAL
            )
        }
    }

    /// A character, as not every icon theme has a heart.
    static func heart() -> Widget {
        let heart = Label("♥\u{FE0E}")
        heart.addCSSClass("support-heart")
        return heart
    }

    init(onLeaveTip: @escaping @MainActor () -> Void, onDecline: @escaping @MainActor () -> Void) {
        let message = Label("TaskMenu is free and open source. If it helps you, you can leave a tip.")
        message.wrap = true
        message.xalign = 0
        let top = Box(orientation: .horizontal, spacing: 12)
        top.appendAll([Self.heart(), message.hexpand()])

        let decline = Button(label: "No Thanks").hexpand()
        decline.onClicked(onDecline)
        let leaveTip = Button(label: "Leave a Tip").hexpand()
        leaveTip.onClicked(onLeaveTip)
        buttons.homogeneous = true
        buttons.appendAll([decline, leaveTip])

        let content = Box(orientation: .vertical, spacing: 12).margins(12)
        content.appendAll([top, buttons])
        let card = Box(orientation: .vertical).cssClass(.card).hexpand()
        card.append(content)
        card.marginStart = 12
        card.marginEnd = 12
        card.marginTop = 6
        card.marginBottom = 2
        widget.append(card)
        widget.visible = false
    }
}
