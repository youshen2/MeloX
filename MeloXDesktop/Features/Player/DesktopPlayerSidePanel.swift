import SwiftUI

struct DesktopPlayerSidePanel: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let selection: DesktopInspector
    let isActive: Bool

    var body: some View {
        ZStack {
            DesktopPlayerInspector(kind: selection, isActive: isActive)
                .id(selection)
                .transition(.opacity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(
            reduceMotion ? nil : DesktopMainWindowMetrics.presentationAnimation,
            value: selection
        )
        .clipped()
        .background {
            if #available(macOS 26.0, *) {
                Color.clear.glassEffect(.regular, in: .rect(cornerRadius: 0))
            } else {
                Rectangle().fill(.ultraThinMaterial)
            }
        }
        .ignoresSafeArea(.container, edges: .top)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(selection.accessibilityTitle)
    }
}

private extension DesktopInspector {
    var accessibilityTitle: String {
        switch self {
        case .lyrics:
            L10n.string("ui.common.lyrics")
        case .queue:
            L10n.string("ui.player.queue")
        }
    }
}
