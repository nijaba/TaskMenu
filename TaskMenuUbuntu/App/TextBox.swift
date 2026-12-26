import Adwaita
import CAdwaita

/// A framed field for text that wraps, growing by lines up to a limit and
/// scrolling past it, with a placeholder while it is empty.
@MainActor
final class TextBox {
    let widget = Overlay()
    let typed = TextView()
    private let scroll: ScrolledWindow
    private let placeholder: Label
    private let lines: ClosedRange<Int>

    init(name: String, lines: ClosedRange<Int>) {
        self.lines = lines
        typed.wrapMode = .wordChar
        typed.leftMargin = 10
        typed.rightMargin = 10
        typed.topMargin = 8
        typed.bottomMargin = 8
        // Tab goes on to the next field.
        typed.acceptsTab = false
        typed.setAccessibleLabel(name)
        scroll = ScrolledWindow(child: typed).cssClass(.card)
        // A scroll bar would keep a single line from being that low.
        scroll.setPolicy(horizontal: .never, vertical: lines.lowerBound > 1 ? .automatic : .external)
        // Or the text's background covers the frame's round corners.
        gtk_widget_set_overflow(scroll.widgetPointer, GTK_OVERFLOW_HIDDEN)
        scroll.propagateNaturalHeight = true
        placeholder = Label(name).halign(.start).valign(.start).cssClass(.dimLabel)
        placeholder.marginStart = 10
        placeholder.marginTop = 8
        gtk_widget_set_can_target(placeholder.widgetPointer, 0)
        widget.child = scroll
        widget.addOverlay(placeholder)
        typed.buffer.onChanged { [weak self] in self?.showPlaceholder() }
        widget.onMap { [weak self] in self?.fitLines() }
        fitLines()
    }

    var text: String {
        get { typed.text }
        // Writing the same text again would move the cursor.
        set { if typed.text != newValue { typed.text = newValue } }
    }

    func focus() { if !typed.hasFocus { _ = typed.grabFocus() } }

    /// Again after a change of the text size.
    func fitLines() {
        var height: CInt = 0
        let layout = gtk_widget_create_pango_layout(typed.widgetPointer, "X")
        pango_layout_get_pixel_size(layout, nil, &height)
        g_object_unref(layout.map(UnsafeMutableRawPointer.init))
        let margins = CInt(typed.topMargin + typed.bottomMargin)
        scroll.setContentHeight(
            CInt(lines.lowerBound) * height + margins ... CInt(lines.upperBound) * height + margins
        )
    }

    private func showPlaceholder() { placeholder.visible = typed.buffer.charCount == 0 }
}

extension ScrolledWindow {
    /// The least height of the content shown, and the most it asks for.
    func setContentHeight(_ range: ClosedRange<CInt>) {
        let pointer = OpaquePointer(widgetPointer)
        // GTK refuses a least height over the most, also in between.
        gtk_scrolled_window_set_max_content_height(pointer, -1)
        gtk_scrolled_window_set_min_content_height(pointer, range.lowerBound)
        gtk_scrolled_window_set_max_content_height(pointer, range.upperBound)
    }
}
