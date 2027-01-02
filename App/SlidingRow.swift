import Adwaita
import CAdwaita

/// A row of a list that slides open when it comes and closed when it goes.
/// With the desktop's animations off, it does so at once.
@MainActor
final class SlidingRow {
    static let duration = 220
    static let styles = """
        .task-list row { transition: background 200ms; }
        .task-list row.leaving { opacity: 0; transition: opacity \(duration)ms; }
        .task-list row.flash { background: alpha(@accent_bg_color, 0.18); }
        """

    let widget = ListBoxRow()
    private let slide = Revealer()

    init() {
        slide.transitionType = GTK_REVEALER_TRANSITION_TYPE_SLIDE_DOWN
        slide.transitionDuration = Self.duration
        slide.revealChild = true
        widget.child = slide
    }

    /// Empty, as high as a row that went elsewhere.
    convenience init(height: Int) {
        self.init()
        let space = Box(orientation: .vertical)
        space.setSizeRequest(width: -1, height: height)
        child = space
    }

    var child: Widget? {
        get { slide.child }
        set { slide.child = newValue }
    }

    /// Before it is put in a list; `open` then slides it open.
    func close() { slide.revealChild = false }

    func open() { slide.revealChild = true }

    /// In its list, on its way out: nobody can use it any more.
    func leave() {
        widget.selectable = false
        gtk_widget_set_can_target(widget.widgetPointer, 0)
        gtk_widget_set_can_focus(widget.widgetPointer, 0)
        widget.addCSSClass("leaving")
        slide.revealChild = false
    }

    /// Lights up for a moment, as a new task does on the Mac.
    func flash() {
        widget.addCSSClass("flash")
        Task { [widget] in
            try? await Task.sleep(for: .milliseconds(900))
            widget.removeCSSClass("flash")
        }
    }
}
