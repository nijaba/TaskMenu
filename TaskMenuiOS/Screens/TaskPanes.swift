import SwiftUI

/// The task list and the open task on iPad: side by side, or in an upright
/// window also one above the other. Or two lists side by side. The divider
/// between them can be dragged.
struct TaskPanes<Tasks: View, Detail: View>: View {
    let isDetailBelow: Bool
    var showsTwoLists = false
    /// Below the list an empty pane would only take its room.
    let showsDetail: Bool
    /// The part of the first pane beside the list that is not the list's.
    var sidebarWidth: CGFloat = 0
    @ViewBuilder let tasks: Tasks
    @ViewBuilder let detail: Detail
    @AppStorage("taskPaneShareBeside") private var shareBeside = 0.42
    @AppStorage("listPaneShare") private var shareOfLists = 0.5
    @AppStorage("taskPaneShareAbove") private var shareAbove = 0.5
    @State private var shareAtDragStart: CGFloat?
    /// Ends also when the system interrupts the drag, unlike `onEnded`.
    @GestureState private var isDragging = false
    @Environment(\.layoutDirection) private var layoutDirection

    var body: some View {
        GeometryReader { proxy in
            let split = split(in: proxy.size)
            let layout = isDetailBelow ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
            let first = showsDetail ? split.firstLength(share) + (isDetailBelow ? 0 : sidebarWidth) : nil
            layout {
                tasks.frame(width: isDetailBelow ? nil : first, height: isDetailBelow ? first : nil)
                if showsDetail {
                    divider(split)
                    detail.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
    }

    private var share: CGFloat { isDetailBelow ? shareAbove : showsTwoLists ? shareOfLists : shareBeside }

    private func setShare(_ share: CGFloat?) {
        if isDetailBelow {
            shareAbove = share ?? 0.5
        } else if showsTwoLists {
            shareOfLists = share ?? 0.5
        } else {
            shareBeside = share ?? 0.42
        }
    }

    private func split(in size: CGSize) -> PaneSplit {
        isDetailBelow
            ? PaneSplit(length: size.height, minFirst: 200, minSecond: 220)
            : PaneSplit(
                length: size.width - sidebarWidth, minFirst: PaneSplit.minListWidth,
                minSecond: showsTwoLists ? PaneSplit.minListWidth : PaneSplit.minTaskWidth
            )
    }

    /// A thin line with a handle; the area that takes the drag is wider.
    private func divider(_ split: PaneSplit) -> some View {
        Rectangle()
            .fill(Color(.separator))
            .frame(width: isDetailBelow ? nil : 1, height: isDetailBelow ? 1 : nil)
            .overlay {
                Capsule()
                    .fill(shareAtDragStart == nil ? Color(.tertiaryLabel) : Color.accentColor)
                    .frame(width: isDetailBelow ? 40 : 5, height: isDetailBelow ? 5 : 40)
            }
            .overlay {
                Color.clear
                    .frame(width: isDetailBelow ? nil : 24, height: isDetailBelow ? 24 : nil)
                    .contentShape(.rect)
                    .hoverEffect()
                    .gesture(drag(split))
                    .onTapGesture(count: 2) { withAnimation { setShare(nil) } }
            }
            .onChange(of: isDragging) { _, isDragging in if !isDragging { shareAtDragStart = nil } }
            .zIndex(1)
            .accessibilityElement()
            .accessibilityLabel("Divider")
            .accessibilityValue("Tasks \(Int((split.clamped(share) * 100).rounded())) percent")
            .accessibilityAction(named: "Reset") { setShare(nil) }
            .accessibilityAdjustableAction { direction in
                let step: CGFloat = direction == .increment ? 0.05 : -0.05
                setShare(split.clamped(split.clamped(share) + step))
            }
    }

    private func drag(_ split: PaneSplit) -> some Gesture {
        // Global: the divider itself moves with the finger.
        DragGesture(minimumDistance: 1, coordinateSpace: .global)
            .onChanged { value in
                let start = shareAtDragStart ?? split.clamped(share)
                shareAtDragStart = start
                let distance = isDetailBelow ? value.translation.height : value.translation.width * (layoutDirection == .rightToLeft ? -1 : 1)
                setShare(split.share(from: start, draggedBy: distance))
            }
            .updating($isDragging) { _, isDragging, _ in isDragging = true }
    }
}
