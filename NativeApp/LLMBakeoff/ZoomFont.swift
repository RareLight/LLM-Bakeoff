import SwiftUI

extension EnvironmentValues {
    @Entry var textZoom: CGFloat = 1
}

private struct ZoomFont: ViewModifier {
    @Environment(\.textZoom) private var zoom
    let font: Font

    func body(content: Content) -> some View {
        content.font(font.scaled(by: zoom))
    }
}

extension View {
    func zoomFont(_ font: Font) -> some View {
        modifier(ZoomFont(font: font))
    }
}
