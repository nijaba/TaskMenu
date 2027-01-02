import SwiftUI

extension FixedView {
    /// Of its tile, its icon and its title.
    var color: Color {
        switch self {
        case .today: .blue
        case .scheduled: .red
        case .all: Color(.systemGray)
        case .completed: .green
        }
    }
}

extension Color {
    /// `#RRGGBB`, the form accounts keep their color in.
    init?(hex: String) {
        guard hex.hasPrefix("#"), hex.count == 7, let value = UInt32(hex.dropFirst(), radix: 16) else { return nil }
        self.init(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }

    /// System orange is too pale for small text on a light background.
    static let readableOrange = Color(uiColor: UIColor {
        $0.userInterfaceStyle == .dark ? .systemOrange : UIColor(red: 0.6, green: 0.3, blue: 0, alpha: 1)
    })
}
