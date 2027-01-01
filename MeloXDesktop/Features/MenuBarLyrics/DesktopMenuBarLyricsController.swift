import AppKit
import Observation
import SwiftUI

/// Owns the menu bar status item that shows the current lyric line.
///
/// Like `DesktopFloatingLyricsPanelController`, this is a singleton started
/// once the main window appears, so it can open the main window through the
/// SwiftUI `openWindow` and `openSettings` actions it is handed.
@MainActor
final class DesktopMenuBarLyricsController: NSObject {
    static let shared = DesktopMenuBarLyricsController()

    private var model: DesktopAppModel?
    private var showMain: () -> Void = {}
    private var showSettings: () -> Void = {}
    private var statusItem: NSStatusItem?
    /// Transparent, click-through windows that draw the lyric over the
    /// status item, one per display, keyed by display ID. See
    /// `installStatusItem()` for why the lyric isn't inside the button.
    private var overlays: [CGDirectDisplayID: NSPanel] = [:]
    private var overlayMetrics: [CGDirectDisplayID: DesktopMenuBarLyricsOverlayMetrics] = [:]
    /// Distance from a display's right edge to the status item, measured
    /// while that display's menu bar was active. Its button frame is exact
    /// only there, and displays lay out their menu bar extras at their own
    /// scale, so another display's distance would place the item wrongly.
    private var statusItemInsets: [CGDirectDisplayID: CGFloat] = [:]
    private var overlayAppearance: NSAppearance?
    private var statusWindowObservers: [NSObjectProtocol] = []
    private var appearanceObservation: NSKeyValueObservation?

    /// Starts following the menu bar lyrics preference. Safe to call again.
    func start(
        model: DesktopAppModel,
        showMain: @escaping () -> Void,
        showSettings: @escaping () -> Void
    ) {
        self.showMain = showMain
        self.showSettings = showSettings
        guard self.model == nil else { return }
        self.model = model
        followPreference()
    }

    private func followPreference() {
        guard let model else { return }
        let isEnabled = withObservationTracking {
            model.settings.menuBarLyrics.isEnabled
        } onChange: {
            Task { @MainActor in
                DesktopMenuBarLyricsController.shared.followPreference()
            }
        }
        if isEnabled {
            installStatusItem()
        } else {
            removeStatusItem()
        }
    }

    private func installStatusItem() {
        guard statusItem == nil, model != nil else { return }

        let item = NSStatusBar.system.statusItem(
            withLength: DesktopMenuBarLyricsView.iconItemWidth
        )
        item.autosaveName = "MeloXMenuBarLyrics"
        guard let button = item.button else {
            NSStatusBar.system.removeStatusItem(item)
            return
        }
        button.title = ""
        button.image = nil
        button.target = self
        button.action = #selector(statusItemClicked(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        button.setAccessibilityLabel(
            L10n.string("ui.desktop.menu_bar_lyrics.title")
        )

        // The lyric is drawn in its own windows over the (empty) button.
        // macOS mirrors a status item into every display's menu bar by
        // re-laying out and snapshotting the button's views whenever they
        // redraw. With an animated lyric inside the button that runs for
        // every frame and every display, saturating the main thread. An
        // empty button gives it nothing to mirror, so each display gets an
        // overlay of its own instead (see `updateOverlays()`).
        statusItem = item
        DispatchQueue.main.async {
            DesktopMenuBarLyricsController.shared.attachOverlay(attempt: 0)
        }
    }

    /// A click-through panel hosting a lyric view. Only the overlay on the
    /// display that holds the status item sizes the item.
    private func makeOverlay(
        metrics: DesktopMenuBarLyricsOverlayMetrics
    ) -> NSPanel? {
        guard let model else { return nil }
        let rootView = DesktopMenuBarLyricsView(
            model: model,
            overlayMetrics: metrics
        ) { width in
            DesktopMenuBarLyricsController.shared.statusItem?.length = width
        }
        .environment(\.locale, model.settings.appLanguage.locale)

        let panel = DesktopMenuBarLyricsOverlayPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.level = NSWindow.Level(
            rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 1
        )
        // No `.fullScreenAuxiliary`: a full-screen space hides its menu bar,
        // so the lyric must not float over the full-screen app either.
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        panel.appearance = overlayAppearance
        let hostingView = NSHostingView(rootView: AnyView(rootView))
        hostingView.sizingOptions = []
        panel.contentView = hostingView
        return panel
    }

    /// Follows the status item's window: its frame (the item moves when its
    /// width changes or it switches displays), its visibility (hidden menu
    /// bar, full-screen apps) and the menu bar's appearance.
    private func attachOverlay(attempt: Int) {
        guard let button = statusItem?.button else { return }
        guard let window = button.window else {
            // The status window can appear a moment after the item.
            guard attempt < 20 else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                DesktopMenuBarLyricsController.shared.attachOverlay(
                    attempt: attempt + 1
                )
            }
            return
        }

        let center = NotificationCenter.default
        let windowNotifications: [Notification.Name] = [
            NSWindow.didMoveNotification,
            NSWindow.didResizeNotification,
            NSWindow.didChangeScreenNotification,
            NSWindow.didChangeOcclusionStateNotification,
        ]
        statusWindowObservers = windowNotifications.map { name in
            center.addObserver(forName: name, object: window, queue: .main) { _ in
                MainActor.assumeIsolated {
                    DesktopMenuBarLyricsController.shared.updateOverlays()
                }
            }
        }
        statusWindowObservers.append(
            center.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification,
                object: nil,
                queue: .main
            ) { _ in
                MainActor.assumeIsolated {
                    DesktopMenuBarLyricsController.shared.updateOverlays()
                }
            }
        )
        appearanceObservation = button.observe(
            \.effectiveAppearance,
            options: [.initial, .new]
        ) { button, _ in
            // AppKit changes `effectiveAppearance` on the main thread.
            MainActor.assumeIsolated {
                let controller = DesktopMenuBarLyricsController.shared
                controller.overlayAppearance = button.effectiveAppearance
                for overlay in controller.overlays.values {
                    overlay.appearance = button.effectiveAppearance
                }
            }
        }
        updateOverlays()
    }

    /// Horizontal span of the camera notch on `screen`, if it has one.
    private static func notchRange(on screen: NSScreen) -> ClosedRange<CGFloat>? {
        guard let left = screen.auxiliaryTopLeftArea,
              let right = screen.auxiliaryTopRightArea,
              right.minX > left.maxX else {
            return nil
        }
        return left.maxX...right.minX
    }

    private static func displayID(of screen: NSScreen) -> CGDirectDisplayID? {
        screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")]
            as? CGDirectDisplayID
    }

    /// Height of `screen`'s menu bar, falling back to `fallback` where the
    /// screen doesn't report one (inactive displays often don't).
    private static func menuBarHeight(
        on screen: NSScreen,
        fallback: CGFloat
    ) -> CGFloat {
        if let notchArea = screen.auxiliaryTopRightArea, notchArea.height > 0 {
            return notchArea.height
        }
        let height = screen.frame.maxY - screen.visibleFrame.maxY
        return height > 0 ? height : fallback
    }

    /// Places one overlay per display.
    ///
    /// The status window lives on the display whose menu bar is active; its
    /// button frame is exact there. Other displays only show snapshots of
    /// the item that we can't query, so their overlays use the same distance
    /// from the right edge (menu bar extras are laid out from the right on
    /// every display) and are dimmed like the rest of an inactive menu bar.
    /// A display hides its overlay while the item would overlap its camera
    /// notch, where macOS draws nothing, and when "Displays have separate
    /// Spaces" is off, because then only the active display has a menu bar.
    private func updateOverlays() {
        guard let button = statusItem?.button,
              let window = button.window,
              window.isVisible else {
            overlays.values.forEach { $0.orderOut(nil) }
            return
        }
        let buttonFrame = window.convertToScreen(
            button.convert(button.bounds, to: nil)
        )
        let center = CGPoint(x: buttonFrame.midX, y: buttonFrame.midY)
        guard let activeScreen = NSScreen.screens.first(where: {
            $0.frame.contains(center)
        }) else {
            overlays.values.forEach { $0.orderOut(nil) }
            return
        }
        let activeBarHeight = Self.menuBarHeight(
            on: activeScreen,
            fallback: buttonFrame.height
        )
        let distanceFromRight = activeScreen.frame.maxX - buttonFrame.maxX
        if let activeID = Self.displayID(of: activeScreen) {
            statusItemInsets[activeID] = distanceFromRight
        }

        var liveIDs = Set<CGDirectDisplayID>()
        for screen in NSScreen.screens {
            guard let id = Self.displayID(of: screen) else { continue }
            liveIDs.insert(id)
            let isActive = screen == activeScreen
            let barHeight = Self.menuBarHeight(on: screen, fallback: activeBarHeight)
            // Use the distance this display showed while it was active. Only
            // a display that has never been active borrows the active one's.
            let inset = isActive
                ? distanceFromRight
                : statusItemInsets[id] ?? distanceFromRight
            let frame = CGRect(
                x: isActive
                    ? buttonFrame.minX
                    : screen.frame.maxX - inset - buttonFrame.width,
                y: screen.frame.maxY - barHeight,
                width: buttonFrame.width,
                height: barHeight
            )
            let isUnderNotch = Self.notchRange(on: screen).map {
                frame.maxX > $0.lowerBound && frame.minX < $0.upperBound
            } ?? false
            // Without "Displays have separate Spaces" only the active
            // display has a menu bar; the others have nothing to sit in.
            let hasMenuBar = isActive || NSScreen.screensHaveSeparateSpaces
            let isVisible = hasMenuBar
                && !isUnderNotch
                && frame.minX >= screen.frame.minX
                && (!isActive || window.occlusionState.contains(.visible))

            guard isVisible else {
                overlays[id]?.orderOut(nil)
                continue
            }
            let metrics = overlayMetrics[id] ?? DesktopMenuBarLyricsOverlayMetrics()
            overlayMetrics[id] = metrics
            // Taller menu bars (notched displays) get larger text.
            let textScale = min(max(barHeight / Self.referenceMenuBarHeight, 1), 1.3)
            if metrics.textScale != textScale {
                metrics.textScale = textScale
            }
            guard let overlay = overlays[id] ?? makeOverlay(metrics: metrics) else {
                continue
            }
            overlays[id] = overlay
            overlay.alphaValue = isActive ? 1 : Self.inactiveMenuBarOpacity
            overlay.setFrame(frame, display: true)
            overlay.orderFrontRegardless()
        }
        // Displays that were disconnected.
        for (id, overlay) in overlays where !liveIDs.contains(id) {
            overlay.orderOut(nil)
            overlay.contentView = nil
            overlays[id] = nil
            overlayMetrics[id] = nil
            statusItemInsets[id] = nil
        }
    }

    /// Menu bar height at which text is drawn at its preferred size.
    private static let referenceMenuBarHeight: CGFloat = 32

    /// Inactive menu bars draw their contents dimmed.
    private static let inactiveMenuBarOpacity: CGFloat = 0.6

    private func removeStatusItem() {
        statusWindowObservers.forEach(NotificationCenter.default.removeObserver)
        statusWindowObservers = []
        appearanceObservation = nil
        for overlay in overlays.values {
            overlay.orderOut(nil)
            overlay.contentView = nil
        }
        overlays = [:]
        overlayMetrics = [:]
        guard let statusItem else { return }
        NSStatusBar.system.removeStatusItem(statusItem)
        self.statusItem = nil
    }

    // MARK: - Menu

    @objc private func statusItemClicked(_ sender: Any?) {
        guard let statusItem, let button = statusItem.button else { return }
        // Attach the menu only for this click so the button keeps routing
        // clicks here and the menu is rebuilt with the current state.
        statusItem.menu = makeMenu()
        button.performClick(nil)
        statusItem.menu = nil
    }

    private func makeMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        guard let model else { return menu }

        let player = model.player
        let hasSong = player.currentSong != nil

        if let song = player.currentSong {
            let header = NSMenuItem(title: song.name, action: nil, keyEquivalent: "")
            header.isEnabled = false
            if !song.artistText.isEmpty {
                header.toolTip = song.artistText
            }
            menu.addItem(header)
            menu.addItem(.separator())
        }

        menu.addItem(item(
            L10n.string(player.isPlaying ? "ui.player.pause" : "ui.common.play"),
            #selector(togglePlayback),
            isEnabled: hasSong
        ))
        menu.addItem(item(
            L10n.string("ui.player.next"),
            #selector(playNext),
            isEnabled: hasSong
        ))
        menu.addItem(item(
            L10n.string("ui.player.previous"),
            #selector(playPrevious),
            isEnabled: hasSong
        ))

        menu.addItem(.separator())
        let romanizationItem = item(
            L10n.string("ui.desktop.menu_bar_lyrics.show_romanization"),
            #selector(toggleRomanization)
        )
        romanizationItem.state =
            model.settings.menuBarLyrics.showsRomanization ? .on : .off
        menu.addItem(romanizationItem)
        menu.addItem(item(
            L10n.string("ui.floating_lyrics.title"),
            #selector(showFloatingLyrics)
        ))
        menu.addItem(item(
            L10n.string("ui.floating_lyrics.open_main"),
            #selector(openMainWindow)
        ))
        menu.addItem(item(
            L10n.string("ui.desktop.menu_bar_lyrics.open_settings"),
            #selector(openSettings)
        ))

        menu.addItem(.separator())
        menu.addItem(item(
            L10n.string("ui.desktop.menu_bar_lyrics.hide"),
            #selector(hideMenuBarLyrics)
        ))
        return menu
    }

    private func item(
        _ title: String,
        _ action: Selector,
        isEnabled: Bool = true
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.isEnabled = isEnabled
        return item
    }

    @objc private func togglePlayback() {
        model?.player.togglePlayback()
    }

    @objc private func playNext() {
        guard let player = model?.player else { return }
        Task { await player.next() }
    }

    @objc private func playPrevious() {
        guard let player = model?.player else { return }
        Task { await player.previous() }
    }

    @objc private func toggleRomanization() {
        model?.settings.menuBarLyrics.showsRomanization.toggle()
    }

    @objc private func showFloatingLyrics() {
        guard let model else { return }
        DesktopFloatingLyricsPanelController.shared.show(
            model: model,
            showMain: showMain
        )
    }

    @objc private func openMainWindow() {
        showMain()
    }

    @objc private func openSettings() {
        // `showSettingsWindow:` no longer reaches the SwiftUI Settings scene;
        // go through the `openSettings` action handed over by the root view.
        DesktopSettingsRoute.shared.open(.menuBarLyrics)
        showSettings()
    }

    @objc private func hideMenuBarLyrics() {
        model?.settings.menuBarLyrics.isEnabled = false
    }
}

/// Borderless panel that never takes focus; clicks pass through to the
/// status item button underneath.
private final class DesktopMenuBarLyricsOverlayPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}
