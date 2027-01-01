import SwiftUI

extension EnvironmentValues {
    /// The size of the widget's text, 1 being the usual one. Set by
    /// `textSize(_:)`, which each platform has with its own `WidgetTextSize`.
    @Entry var widgetTextScale: Double = 1
}

extension View {
    /// The system font at `size` points for the usual text size, and in
    /// proportion for the others.
    func scaledFont(_ size: CGFloat, weight: Font.Weight = .regular) -> some View {
        modifier(ScaledFontModifier(size: size, weight: weight))
    }
}

private struct ScaledFontModifier: ViewModifier {
    @Environment(\.widgetTextScale) private var scale
    let size: CGFloat
    let weight: Font.Weight

    func body(content: Content) -> some View {
        content.font(.system(size: size * scale, weight: weight))
    }
}
