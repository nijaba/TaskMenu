import Foundation

/// The text size of the lists and editors, as a scale of the normal size. The
/// steps are fixed so ⌘+ and ⌘− always land on the same sizes, like a
/// browser's zoom.
enum WindowTextScale {
    static let steps: [Double] = [0.8, 0.9, 1.0, 1.15, 1.3, 1.5, 1.75, 2.0]
    static let defaultScale = 1.0

    static var smallest: Double { steps[0] }
    static var largest: Double { steps[steps.count - 1] }

    /// The step closest to `scale`, so a value from another build or a hand
    /// edit still lands on one of the sizes.
    static func snapped(_ scale: Double) -> Double {
        guard scale.isFinite else { return defaultScale }
        return steps.min { abs($0 - scale) < abs($1 - scale) } ?? defaultScale
    }

    /// The next step up, or nil at the largest size.
    static func bigger(than scale: Double) -> Double? {
        let current = snapped(scale)
        return steps.first { $0 > current + 0.001 }
    }

    /// The next step down, or nil at the smallest size.
    static func smaller(than scale: Double) -> Double? {
        let current = snapped(scale)
        return steps.last { $0 < current - 0.001 }
    }

    /// "115%", for the menu.
    static func percentLabel(_ scale: Double) -> String {
        "\(Int((snapped(scale) * 100).rounded()))%"
    }
}
