#if canImport(CoreGraphics)
import CoreGraphics
#else
import Foundation
#endif

/// Layout of the resizable window, chosen from its content size. The
/// popover is always `.compact`.
enum TaskLayoutTier: Equatable, Sendable, CaseIterable {
    /// Under 480 pt wide or 200 pt tall: list name, count, one-line rows.
    case tiny
    /// 480–560 pt: the popover's layout.
    case compact
    /// 560–800 pt: the list with the task editor beside it.
    case wide
    /// 800 pt and up: two lists side by side when that setting is on,
    /// otherwise like `.wide`.
    case twoLists

    static let tinyMaximumWidth: CGFloat = 480
    static let tinyMaximumHeight: CGFloat = 200
    /// Room for the 320 pt editor beside a usable list.
    static let wideMinimumWidth: CGFloat = 560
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

    /// Most lines of notes a task row shows under its title.
    var notesPreviewLines: Int {
        switch self {
        case .tiny: 0
        case .compact: 1
        case .wide: 2
        case .twoLists: 3
        }
    }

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
