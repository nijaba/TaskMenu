import Adwaita
import CAdwaita

/// An account's icon in its color. The names are the Mac's symbols; the
/// drawings are our own, since the desktop's icon themes lack most of them.
@MainActor
final class AccountBadge {
    /// Kept by the widget, which outlives the badge in a menu or a row.
    private final class Drawing {
        var path: OpaquePointer? {
            didSet { oldValue.map(gsk_path_unref) }
        }
        var color = AccountBadge.color(nil)

        deinit { path.map(gsk_path_unref) }
    }

    let widget = DrawingArea()
    private let drawing = Drawing()

    init(iconName: String?, colorHex: String?, size: Int = 16) {
        widget.contentWidth = size
        widget.contentHeight = size
        _ = widget.valign(.center)
        show(iconName: iconName, colorHex: colorHex)
        widget.setDrawFunc { [drawing] context, width, height in
            guard let path = drawing.path else { return }
            let scale = Double(min(width, height)) / 16
            context.scale(x: scale, y: scale)
            context.setSourceRGB(drawing.color.red, drawing.color.green, drawing.color.blue)
            context.setLineWidth(1.4)
            context.setLineCap(CAIRO_LINE_CAP_ROUND)
            context.setLineJoin(CAIRO_LINE_JOIN_ROUND)
            gsk_path_to_cairo(path, context.pointer)
            context.stroke()
        }
    }

    convenience init(_ account: AccountSummary) {
        self.init(iconName: account.iconName, colorHex: account.colorHex)
    }

    /// The icon, or none for nil.
    func show(_ account: AccountSummary?) {
        widget.visible = account != nil
        show(iconName: account?.iconName, colorHex: account?.colorHex)
    }

    func show(iconName: String?, colorHex: String?) {
        drawing.path = gsk_path_parse(Self.drawings[AccountIcon.resolved(iconName)] ?? "")
        drawing.color = Self.color(colorHex)
        widget.queueDraw()
    }

    nonisolated static func color(_ hex: String?) -> RGBA {
        hex.flatMap { RGBA(hex: $0) } ?? RGBA(red: 0.5, green: 0.5, blue: 0.5)
    }

    /// What screen readers say for an icon.
    static func title(_ iconName: String) -> String {
        switch iconName {
        case "building.2": "Building"
        case "graduationcap": "Graduation cap"
        default: iconName.capitalized
        }
    }

    /// Lines on a 16 by 16 grid, as SVG paths.
    static let drawings: [String: String] = [
        "person": "M8 2.5 A2.75 2.75 0 1 1 8 8 A2.75 2.75 0 1 1 8 2.5 Z M2.75 13.5 C2.75 10.7 5 9.75 8 9.75 S13.25 10.7 13.25 13.5 Z",
        "briefcase": "M2 5 H14 V13 H2 Z M5.75 5 V2.75 H10.25 V5 M2 8.5 H14",
        "house": "M1.75 8 L8 2.25 L14.25 8 M3.75 6.75 V13.5 H12.25 V6.75 M6.75 13.5 V10 H9.25 V13.5",
        "building.2": "M2.75 13.5 V2.5 H8.75 V13.5 M8.75 6.5 H13.25 V13.5 M1.5 13.5 H14.5 M4.75 5 H6.75 M4.75 7.5 H6.75 M4.75 10 H6.75 M11 9 V9.1 M11 11 V11.1",
        "graduationcap": "M1.5 6 L8 3 L14.5 6 L8 9 Z M4.25 7.5 V11 C6 12.75 10 12.75 11.75 11 V7.5 M14.5 6 V10.5",
        "heart": "M8 13.5 C2.5 9.8 1.75 7.2 2.2 5.5 C2.9 3 6.3 2.4 8 5 C9.7 2.4 13.1 3 13.8 5.5 C14.25 7.2 13.5 9.8 8 13.5 Z",
        "star": "M8 1.9 L9.9 6 L14.3 6.5 L11 9.5 L11.9 13.9 L8 11.7 L4.1 13.9 L5 9.5 L1.7 6.5 L6.1 6 Z",
        "cart": "M1.5 2.5 H3.5 L5.25 10 H12.5 L14 4.75 H4 M6 13 V13.1 M11.75 13 V13.1",
        "airplane": "M8 1.75 C8.8 1.75 9 2.75 9 3.75 V6 L14.25 9.25 V10.75 L9 9.25 V12 L10.5 13.25 V14.25 L8 13.5 L5.5 14.25 V13.25 L7 12 V9.25 L1.75 10.75 V9.25 L7 6 V3.75 C7 2.75 7.2 1.75 8 1.75 Z",
        "hammer": "M3.25 2.75 H10.5 L13 5.5 H3.25 Z M6 5.5 H8.75 V14 H6 Z",
        "leaf": "M2.5 13.75 L9 7.25 M4 12.25 C2 6.5 6 3 13.5 2.5 C13.5 9.5 10 14 4 12.25 Z",
        "sparkles": "M6.5 3 L7.8 7.2 L12 8.5 L7.8 9.8 L6.5 14 L5.2 9.8 L1 8.5 L5.2 7.2 Z M12.75 1.5 V4.5 M11.25 3 H14.25",
    ]
}
