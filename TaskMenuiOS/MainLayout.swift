import SwiftUI

/// How the lists, the tasks and the open task share the window.
enum MainLayout {
    /// One screen at a time: iPhone upright, and a narrow iPad window.
    case stack
    /// iPhone on its side: lists and tasks, or tasks and the open task.
    case pair
    /// iPad: lists in the sidebar, tasks and the open task in two panes.
    case panes

    init(horizontal: UserInterfaceSizeClass?, vertical: UserInterfaceSizeClass?) {
        if vertical == .compact {
            self = .pair
        } else {
            self = horizontal == .regular ? .panes : .stack
        }
    }

    /// Whether two lists fit side by side.
    static func hasRoomForTwoLists(in window: CGSize) -> Bool { window.width >= 700 }

    /// Whether the lists fit beside two panes that keep their minimum width.
    static func hasRoomForSidebar(in window: CGSize, sidebarWidth: CGFloat) -> Bool {
        window.width > window.height
            && window.width >= sidebarWidth + PaneSplit.minListWidth + PaneSplit.minTaskWidth
    }
}

/// The sizes of two panes with a divider between them that can be dragged.
struct PaneSplit {
    static let minListWidth: CGFloat = 280
    static let minTaskWidth: CGFloat = 320

    let length: CGFloat
    let minFirst: CGFloat
    let minSecond: CGFloat

    /// The first pane's share, so that both keep their minimum. Without room
    /// for both minimums they shrink alike.
    func clamped(_ share: CGFloat) -> CGFloat {
        guard length > 0 else { return share }
        let minimums = minFirst + minSecond
        guard length > minimums else { return minFirst / minimums }
        return min(max(share, minFirst / length), 1 - minSecond / length)
    }

    func firstLength(_ share: CGFloat) -> CGFloat { (length * clamped(share)).rounded() }

    /// The share after dragging the divider by `distance`.
    func share(from start: CGFloat, draggedBy distance: CGFloat) -> CGFloat {
        guard length > 0 else { return start }
        return clamped(clamped(start) + distance / length)
    }
}

/// Changing the layout builds the screens anew, which would close a sheet and
/// lose what was typed in it. The change waits while one is open.
@MainActor
@Observable
final class LayoutHold {
    private var holders: Set<UUID> = []
    var isHeld: Bool { !holders.isEmpty }

    func set(_ holds: Bool, for holder: UUID) {
        if holds { holders.insert(holder) } else { holders.remove(holder) }
    }
}

extension View {
    /// A list or form that starts right under the bar, with its sections close
    /// together.
    func compactTop() -> some View {
        contentMargins(.top, 4, for: .scrollContent).listSectionSpacing(.compact)
    }

    /// Keeps the layout as it is while this screen shows a sheet or a question.
    func holdsLayout(while isPresenting: Bool) -> some View {
        modifier(HoldsLayout(isPresenting: isPresenting))
    }
}

private struct HoldsLayout: ViewModifier {
    let isPresenting: Bool
    @Environment(LayoutHold.self) private var hold: LayoutHold?
    @State private var id = UUID()

    func body(content: Content) -> some View {
        content
            .onChange(of: isPresenting) { hold?.set(isPresenting, for: id) }
            .onAppear { hold?.set(isPresenting, for: id) }
            .onDisappear { hold?.set(false, for: id) }
    }
}
