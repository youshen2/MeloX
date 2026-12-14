// Run from the repository root on macOS 15 or later:
// xcrun swiftc -parse-as-library -O \
//   MeloXDesktop/Features/Sidebar/DesktopSidebarVisibilityLock.swift \
//   Tests/Navigation/DesktopSidebarVisibilityChecks.swift \
//   -o /tmp/melox-sidebar-checks && /tmp/melox-sidebar-checks
import AppKit
import SwiftUI

@main
struct DesktopSidebarVisibilityChecks {
    @MainActor
    static func main() {
        _ = NSApplication.shared
        let window = NSWindow()
        let toolbar = NSToolbar()
        window.toolbar = toolbar
        toolbar.insertItem(withItemIdentifier: .toggleSidebar, at: 0)
        let toggle = toolbar.items[0]
        let coordinator = DesktopSidebarVisibilityLock.Coordinator(
            sidebarFrame: .constant(.zero), reservedBottomInset: 0
        )
        coordinator.attach(to: window)
        precondition(toggle.isHidden)

        // A navigation update can reuse the item without an insertion or window update.
        for _ in 0..<20 {
            toggle.isHidden = false
            precondition(toggle.isHidden, "The toggle must stay hidden within the same update")
        }

        let replacement = NSToolbar()
        window.toolbar = replacement
        toggle.isHidden = false
        precondition(!toggle.isHidden, "The previous toolbar should no longer be locked")
        replacement.insertItem(withItemIdentifier: .toggleSidebar, at: 0)
        let newToggle = replacement.items[0]
        precondition(newToggle.isHidden)
        newToggle.isHidden = false
        precondition(newToggle.isHidden)

        replacement.insertItem(withItemIdentifier: .flexibleSpace, at: 1)
        precondition(!replacement.items[1].isHidden)
        coordinator.detach()
        newToggle.isHidden = false
        precondition(!newToggle.isHidden, "Detaching must release the toggle")
        print("Passed sidebar toggle reuse, toolbar replacement and detachment")
    }
}
