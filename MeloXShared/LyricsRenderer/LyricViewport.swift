import SwiftUI

nonisolated enum LyricViewport: Hashable {
    case visible
}

extension View {
    /// Scroll targets move immediately while their text follows a spring.
    /// Mount one more viewport on each side so outgoing rows survive that gap.
    func retainingLyricRows(height: CGFloat) -> some View {
        contentMargins(.vertical, height, for: .scrollContent)
            .padding(.vertical, -height)
            .coordinateSpace(name: LyricViewport.visible)
            .contentShape(.interaction, Rectangle())
    }
}
