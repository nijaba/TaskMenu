import CoreGraphics

/// Layout of the resizable window, chosen from its content size.
enum TaskLayoutTier: Equatable, Sendable {
    case tiny
    case compact
    case wide
    case twoLists

    static func tier(for size: CGSize, previous: TaskLayoutTier?) -> TaskLayoutTier {
        .compact
    }
}
