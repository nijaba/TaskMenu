import Adwaita
import CAdwaita

/// A framed field for text that wraps, growing by lines up to a limit and
/// scrolling past it, with a placeholder while it is empty.
@MainActor
final class TextBox {
    let widget = Overlay()
    let typed = TextView()
    let scroll: ScrolledWindow
    private let placeholder: Label
    private let lines: ClosedRange<Int>
    private let keepsHeight: Bool
    /// Fewer lines than `lines` allows, for now.
    var mostLines: Int? { didSet { if mostLines != oldValue { fitLines() } } }

    /// `keepsHeight`: shows its lines also where there is little height,
    /// instead of scrolling.
    init(name: String, lines: ClosedRange<Int>, keepsHeight: Bool = false) {
        self.lines = lines
        self.keepsHeight = keepsHeight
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
        typed.buffer.onChanged { [weak self] in
            self?.showPlaceholder()
            if keepsHeight { self?.fitLines() }
        }
        if keepsHeight {
            typed.onSizeAllocate { [weak self] _, _ in
                // Not inside GTK's layout pass.
                Task { @MainActor in self?.fitLines() }
            }
        }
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
        let line = height(of: "X", width: nil)
        let margins = CInt(typed.topMargin + typed.bottomMargin)
        let most = CInt(mostLines ?? lines.upperBound) * line
        var least = CInt(lines.lowerBound) * line
        if keepsHeight, typed.width > 0 {
            least = min(max(least, height(of: text, width: typed.width - typed.leftMargin - typed.rightMargin)), most)
        }
        scroll.setContentHeight(least + margins ... most + margins)
    }

    /// `text` as the field draws it, wrapped at `width`.
    private func height(of text: String, width: Int?) -> CInt {
        var height: CInt = 0
        let layout = gtk_widget_create_pango_layout(typed.widgetPointer, text)
        if let width {
            pango_layout_set_width(layout, CInt(max(width, 1)) * PANGO_SCALE)
            pango_layout_set_wrap(layout, PANGO_WRAP_WORD_CHAR)
        }
        pango_layout_get_pixel_size(layout, nil, &height)
        g_object_unref(layout.map(UnsafeMutableRawPointer.init))
        return height
    }

    /// How high that many lines are, with the field's margins.
    func height(ofLines count: Int) -> CInt {
        CInt(count) * height(of: "X", width: nil) + CInt(typed.topMargin + typed.bottomMargin)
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
