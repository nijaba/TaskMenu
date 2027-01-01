/// What a list has room for in its pane.
struct PaneRoom: Equatable {
    /// One line a task, as in a tiny window.
    var isTiny = false
    /// Room for the list's name and its tasks only.
    var isCramped = false
    var notesLines = 1
    /// Refresh and Sort, which are in the menu otherwise.
    var hasHeaderButtons = true
    var hasCount = true
    /// All of the window's buttons, if they are in this pane at all.
    var hasWindowButtons = true
    /// The thank-you card, and still some tasks over it.
    var hasSupportCard = true
    /// The card's two buttons go below each other.
    var isNarrow = false
    /// The first list of the window has what is about all of it.
    var isFirst = true

    /// For a pane of this size. `isAlone`: the window shows nothing else, and
    /// its own rules for tiny sizes hold. `isInPanes`: among split panes.
    init(width: Int, height: Int, tier: TaskLayoutTier, isAlone: Bool, isInPanes: Bool, isWindowCramped: Bool) {
        // As in the Mac's panel.
        notesLines = switch width {
        case ..<(isInPanes ? 320 : 400): 1
        case ..<560: 2
        default: 3
        }
        if isAlone {
            isTiny = tier.isTiny
            isCramped = isWindowCramped
            hasWindowButtons = !isCramped
        } else {
            isCramped = height < 230
            hasWindowButtons = width >= 340
        }
        hasHeaderButtons = !isTiny && !isCramped && width >= 320
        hasSupportCard = !isTiny && !isCramped && height >= 420
        isNarrow = width < 300
        // Beside another list the name needs it.
        hasCount = width >= (isAlone ? 200 : 400)
    }

    init() {}
}
