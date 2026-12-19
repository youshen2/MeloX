import AppKit
import SwiftUI

/// Keeps the native sidebar-backed `TabView` permanently visible.
///
/// SwiftUI can remove its standard toolbar item, but it does not expose the
/// AppKit flags that prevent a macOS sidebar from being collapsed by dragging
/// its divider or by resizing the window. This probe also reports the native
/// sidebar frame so SwiftUI can align fixed content with the resizable column.
/// The sidebar content itself remains fully SwiftUI-owned.
struct DesktopSidebarVisibilityLock: NSViewRepresentable {
    @Binding private var sidebarFrame: CGRect
    let reservedBottomInset: CGFloat

    init(
        sidebarFrame: Binding<CGRect>,
        reservedBottomInset: CGFloat = 0
    ) {
        _sidebarFrame = sidebarFrame
        self.reservedBottomInset = reservedBottomInset
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(
            sidebarFrame: $sidebarFrame,
            reservedBottomInset: reservedBottomInset
        )
    }

    func makeNSView(context: Context) -> DesktopSidebarVisibilityProbe {
        let probe = DesktopSidebarVisibilityProbe()
        probe.windowDidChange = { [weak coordinator = context.coordinator] window in
            coordinator?.attach(to: window)
        }
        return probe
    }

    func updateNSView(
        _ nsView: DesktopSidebarVisibilityProbe,
        context: Context
    ) {
        context.coordinator.sidebarFrame = $sidebarFrame
        context.coordinator.reservedBottomInset = reservedBottomInset
        context.coordinator.attach(to: nsView.window)
    }

    static func dismantleNSView(
        _ nsView: DesktopSidebarVisibilityProbe,
        coordinator: Coordinator
    ) {
        nsView.windowDidChange = nil
        coordinator.detach()
    }

    @MainActor
    final class Coordinator {
        private weak var installedWindow: NSWindow?
        private weak var installedSidebarItem: NSSplitViewItem?
        private weak var installedSidebarScrollView: NSScrollView?
        private var windowObservers: [NSObjectProtocol] = []
        private let toggleObservations = NSMapTable<NSToolbarItem, NSKeyValueObservation>.weakToStrongObjects()
        private var deferredConfigurationTask: Task<Void, Never>?
        private var frameReportingTask: Task<Void, Never>?
        private var reportedSidebarFrame: CGRect?
        private var originalBottomContentInset: CGFloat?
        var sidebarFrame: Binding<CGRect>
        var reservedBottomInset: CGFloat

        init(
            sidebarFrame: Binding<CGRect>,
            reservedBottomInset: CGFloat
        ) {
            self.sidebarFrame = sidebarFrame
            self.reservedBottomInset = reservedBottomInset
        }

        func attach(to window: NSWindow?) {
            guard installedWindow !== window else {
                configureWindow()
                return
            }

            detach()
            installedWindow = window

            guard let window else { return }
            let notifications = NotificationCenter.default
            windowObservers = [
                notifications.addObserver(
                    forName: NSWindow.didUpdateNotification,
                    object: window,
                    queue: .main
                ) { [weak self] _ in
                    MainActor.assumeIsolated {
                        self?.configureWindow()
                    }
                },
                // Tab changes can reinsert the toggle before the next window update.
                notifications.addObserver(
                    forName: NSToolbar.willAddItemNotification,
                    object: nil,
                    queue: nil
                ) { [weak self] notification in
                    MainActor.assumeIsolated {
                        guard let self, let toolbar = notification.object as? NSToolbar,
                              toolbar === self.installedWindow?.toolbar,
                              let item = notification.userInfo?[NSToolbarUserInfoKey.itemKey.rawValue]
                                as? NSToolbarItem else { return }
                        self.hideSidebarToggle(item)
                    }
                }
            ]

            configureWindow()
            deferredConfigurationTask = Task { @MainActor [weak self] in
                await Task.yield()
                guard !Task.isCancelled else { return }
                self?.configureWindow()
            }
        }

        func detach() {
            deferredConfigurationTask?.cancel()
            deferredConfigurationTask = nil
            frameReportingTask?.cancel()
            frameReportingTask = nil

            for observer in windowObservers {
                NotificationCenter.default.removeObserver(observer)
            }
            windowObservers.removeAll()
            toggleObservations.removeAllObjects()
            restoreOriginalBottomContentInset()
            installedSidebarItem = nil
            installedSidebarScrollView = nil
            installedWindow = nil
            reportedSidebarFrame = nil
            originalBottomContentInset = nil
        }

        private func configureWindow() {
            guard let window = installedWindow else { return }
            window.toolbar?.items.forEach(hideSidebarToggle)

            if let installedSidebarItem,
               installedSidebarItem.viewController.view.window === window {
                lock(installedSidebarItem)
                return
            }
            installedSidebarItem = nil

            var configuredControllers = Set<ObjectIdentifier>()
            if let rootViewController = window.contentViewController {
                lockSidebarItems(
                    below: rootViewController,
                    configuredControllers: &configuredControllers
                )
            }
            if let contentView = window.contentView {
                lockSidebarItems(
                    below: contentView,
                    configuredControllers: &configuredControllers
                )
            }
        }

        private func hideSidebarToggle(_ item: NSToolbarItem) {
            let identifier = item.itemIdentifier
            let rawIdentifier = identifier.rawValue.lowercased()
            guard identifier == .toggleSidebar
                || (rawIdentifier.contains("sidebar") && rawIdentifier.contains("toggle")) else { return }

            // Navigation can unhide an existing item without posting willAddItem.
            // Re-hide it synchronously, before AppKit lays out its glass background.
            if toggleObservations.object(forKey: item) == nil {
                let observation = item.observe(\.isHidden) { [weak self] item, _ in
                    MainActor.assumeIsolated {
                        guard !item.isHidden, let toolbar = self?.installedWindow?.toolbar,
                              item.toolbar === toolbar else { return }
                        item.isHidden = true
                    }
                }
                toggleObservations.setObject(observation, forKey: item)
            }

            // The standard toggle needs its button border disabled on the view itself.
            if let button = item.view as? NSButton, button.isBordered {
                button.isBordered = false
            }
            if let view = item.view, !view.isHidden { view.isHidden = true }
            if !item.isHidden { item.isHidden = true }
        }

        private func lockSidebarItems(
            below viewController: NSViewController,
            configuredControllers: inout Set<ObjectIdentifier>
        ) {
            if let splitViewController = viewController as? NSSplitViewController {
                lockSidebarItems(
                    in: splitViewController,
                    configuredControllers: &configuredControllers
                )
            }

            for child in viewController.children {
                lockSidebarItems(
                    below: child,
                    configuredControllers: &configuredControllers
                )
            }
        }

        private func lockSidebarItems(
            below view: NSView,
            configuredControllers: inout Set<ObjectIdentifier>
        ) {
            if let splitView = view as? NSSplitView,
               let splitViewController = splitView.delegate
                as? NSSplitViewController {
                lockSidebarItems(
                    in: splitViewController,
                    configuredControllers: &configuredControllers
                )
            }

            for subview in view.subviews {
                lockSidebarItems(
                    below: subview,
                    configuredControllers: &configuredControllers
                )
            }
        }

        private func lockSidebarItems(
            in splitViewController: NSSplitViewController,
            configuredControllers: inout Set<ObjectIdentifier>
        ) {
            let identifier = ObjectIdentifier(splitViewController)
            guard configuredControllers.insert(identifier).inserted else {
                return
            }

            for item in splitViewController.splitViewItems
            where item.behavior == .sidebar {
                installedSidebarItem = item
                lock(item)
            }
        }

        private func lock(_ item: NSSplitViewItem) {
            if item.isCollapsed {
                item.isCollapsed = false
            }
            if item.canCollapse {
                item.canCollapse = false
            }
            if item.canCollapseFromWindowResize {
                item.canCollapseFromWindowResize = false
            }
            if item.isSpringLoaded {
                item.isSpringLoaded = false
            }

            reserveFooterSpace(below: item.viewController.view)
            reportFrame(of: item)
        }

        private func reserveFooterSpace(below view: NSView) {
            guard let scrollView = firstScrollView(below: view) else { return }

            if installedSidebarScrollView !== scrollView {
                restoreOriginalBottomContentInset()
                installedSidebarScrollView = scrollView
                originalBottomContentInset = scrollView.contentInsets.bottom
            }

            var contentInsets = scrollView.contentInsets
            contentInsets.bottom = (originalBottomContentInset ?? 0)
                + reservedBottomInset
            guard abs(scrollView.contentInsets.bottom - contentInsets.bottom)
                > .ulpOfOne else {
                return
            }
            scrollView.contentInsets = contentInsets
        }

        private func firstScrollView(below view: NSView) -> NSScrollView? {
            if let scrollView = view as? NSScrollView {
                return scrollView
            }

            for subview in view.subviews {
                if let scrollView = firstScrollView(below: subview) {
                    return scrollView
                }
            }
            return nil
        }

        private func restoreOriginalBottomContentInset() {
            guard let scrollView = installedSidebarScrollView,
                  let originalBottomContentInset else {
                return
            }

            var contentInsets = scrollView.contentInsets
            contentInsets.bottom = originalBottomContentInset
            scrollView.contentInsets = contentInsets
        }

        private func reportFrame(of item: NSSplitViewItem) {
            guard let contentView = installedWindow?.contentView else { return }

            let sidebarView = item.viewController.view
            let frame = sidebarView.convert(sidebarView.bounds, to: contentView)
            guard frame.width > 0,
                  frame.height > 0,
                  reportedSidebarFrame != frame else {
                return
            }

            reportedSidebarFrame = frame
            frameReportingTask?.cancel()
            frameReportingTask = Task { @MainActor [weak self] in
                await Task.yield()
                guard !Task.isCancelled,
                      self?.reportedSidebarFrame == frame else {
                    return
                }
                self?.sidebarFrame.wrappedValue = frame
            }
        }
    }
}

final class DesktopSidebarVisibilityProbe: NSView {
    var windowDidChange: ((NSWindow?) -> Void)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        windowDidChange?(window)
    }
}
