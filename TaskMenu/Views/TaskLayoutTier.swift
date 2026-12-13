import CoreGraphics

/// Layout of the resizable window, chosen from its content size. The
/// popover is always `.compact`. In this release `.wide` and `.twoLists`
/// render like `.compact`, stretched; only the tiers and thresholds exist.
enum TaskLayoutTier: Equatable, Sendable, CaseIterable {
    /// Under 240 pt wide or 200 pt tall: list name, count, one-line rows.
    case tiny
    /// 240–480 pt: the popover's layout.
    case compact
    /// 480–800 pt.
    case wide
    /// 800 pt and up.
    case twoLists

    static let tinyMaximumWidth: CGFloat = 240
    static let tinyMaximumHeight: CGFloat = 200
    static let wideMinimumWidth: CGFloat = 480
    static let twoListsMinimumWidth: CGFloat = 800
    /// How far past a boundary the size must go to leave the previous tier,
    /// so a window resting on a boundary does not flicker between two.
    static let hysteresis: CGFloat = 16

    static func tier(for size: CGSize, previous: TaskLayoutTier?) -> TaskLayoutTier {
        if let previous, previous.contains(size, slack: hysteresis) {
            return previous
        }
        return allCases.first { $0.contains(size, slack: 0) } ?? .compact
    }

    var isTiny: Bool { self == .tiny }

    /// Whether `size` belongs to this tier, with its range widened by `slack`
    /// on every side.
    private func contains(_ size: CGSize, slack: CGFloat) -> Bool {
        switch self {
        case .tiny:
            return size.width < Self.tinyMaximumWidth + slack || size.height < Self.tinyMaximumHeight + slack
        case .compact:
            return fitsHeight(size, slack: slack)
                && size.width >= Self.tinyMaximumWidth - slack
                && size.width < Self.wideMinimumWidth + slack
        case .wide:
            return fitsHeight(size, slack: slack)
                && size.width >= Self.wideMinimumWidth - slack
                && size.width < Self.twoListsMinimumWidth + slack
        case .twoLists:
            return fitsHeight(size, slack: slack) && size.width >= Self.twoListsMinimumWidth - slack
        }
    }

    private func fitsHeight(_ size: CGSize, slack: CGFloat) -> Bool {
        size.height >= Self.tinyMaximumHeight - slack
    }
}
