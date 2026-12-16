import SwiftUI

struct DesktopRootView: View {
    @Environment(DesktopAppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isNowPlayingLayerMounted = false
    @State private var isNowPlayingRenderingActive = false
    @State private var isWindowFullScreen = false
    @State private var isContentVisible = true

    var body: some View {
        @Bindable var ui = model.ui

        ZStack {
            if isContentVisible { DesktopSidebar() }

            GeometryReader { proxy in
                if isContentVisible && (ui.isNowPlayingPresented || isNowPlayingLayerMounted) {
                    nowPlayingLayer(
                        isPresented: ui.isNowPlayingPresented,
                        isRenderingActive: isNowPlayingRenderingActive
                    )
                    .frame(
                        width: proxy.size.width,
                        height: proxy.size.height
                    )
                    .offset(
                        y: ui.isNowPlayingPresented
                            ? 0
                            : proxy.size.height
                    )
                    .allowsHitTesting(ui.isNowPlayingPresented)
                    .accessibilityHidden(!ui.isNowPlayingPresented)
                    .transition(.move(edge: .bottom))
                }
            }
            .ignoresSafeArea(.container, edges: .top)
            .zIndex(1)
            .animation(
                reduceMotion
                    ? nil
                    : DesktopPlayerMotion.nowPlayingPresentation,
                value: ui.isNowPlayingPresented
            )
        }
        .toolbar(removing: .sidebarToggle)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("ui.recognition.title", systemImage: "waveform") {
                    ui.sheet = .recognition
                }
                .help(L10n.string("ui.recognition.title"))
                .disabled(ui.sheet != nil)
            }
        }
        .toolbarVisibility(
            ui.isNowPlayingPresented && isWindowFullScreen ? .hidden : .automatic,
            for: .windowToolbar
        )
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        .background {
            ZStack {
                DesktopMainWindowConfiguration(
                    isPlayerSidePanelPresented: ui.inspector != nil,
                    isPlayerPresented: ui.isNowPlayingPresented,
                    isFullScreen: $isWindowFullScreen,
                    isContentVisible: $isContentVisible
                )

                DesktopNowPlayingLeadingAccessoryInstaller(
                    isPresented: ui.isNowPlayingPresented && !isWindowFullScreen,
                    close: {
                        model.ui.isNowPlayingPresented = false
                    },
                    openMiniPlayer: openMiniPlayer
                )

                DesktopNowPlayingTrailingAccessoryInstaller(
                    isPresented: ui.isNowPlayingPresented
                        && !isWindowFullScreen
                        && model.playbackVolume.isControlVisible,
                    model: model
                )
            }
            .allowsHitTesting(false)
        }
        .containerBackground(for: .window) {
            Color(nsColor: .windowBackgroundColor)
        }
        .tint(.red)
        .desktopLaunchExperience()
        .onAppear {
            DesktopFloatingLyricsPanelController.shared.restoreIfNeeded(model: model) {
                NSApp.activate(ignoringOtherApps: true)
                openWindow(id: "main")
            }
            DesktopMenuBarLyricsController.shared.start(
                model: model,
                showMain: {
                    NSApp.activate(ignoringOtherApps: true)
                    openWindow(id: "main")
                },
                showSettings: {
                    NSApp.activate(ignoringOtherApps: true)
                    openSettings()
                }
            )
        }
        .onOpenURL { url in
            guard let link = MusicDeepLink(url) else { return }
            ui.isNowPlayingPresented = false
            if model.settings.hasCompletedOnboarding { ui.sheet = nil }
            switch link.resource {
            case .song: ui.navigate(to: .song(link.id))
            case .playlist: ui.navigate(to: .playlist(link.id))
            case .album: ui.navigate(to: .album(link.id))
            case .artist: ui.navigate(to: .artist(link.id))
            }
        }
        .task { await model.bootstrap() }
        .task(id: isContentVisible) {
            model.library.setBrowsingVisible(isContentVisible)
            if !isContentVisible { LocalMusicImageCache.shared.releaseImages() }
            var ids = isContentVisible ? [] : model.player.queue.prefix(64).map(\.id)
            if let id = model.player.currentSong?.id { ids.append(id) }
            await LocalLibraryRuntime.shared.setBackgroundPlayback(!isContentVisible, retainingPlaybackIDs: Set(ids))
        }
        .task(id: ui.isNowPlayingPresented) {
            await updateNowPlayingLifecycle(
                isPresented: ui.isNowPlayingPresented
            )
        }
        .sheet(item: $ui.sheet) { sheet in
            DesktopSheetView(sheet: sheet)
                .environment(model)
        }
        .alert(
            L10n.string("ui.error.operation_failed.title"),
            isPresented: Binding(
                get: { model.library.operationErrorMessage != nil },
                set: {
                    if !$0 {
                        model.library.clearOperationError()
                    }
                }
            )
        ) {
            Button("ui.common.ok") { model.library.clearOperationError() }
        } message: {
            Text(
                model.library.operationErrorMessage
                    ?? L10n.string("ui.error.netease_operation_incomplete")
            )
        }
        .alert(
            L10n.string("ui.error.heart_mode_launch.title"),
            isPresented: Binding(
                get: { model.launchErrorMessage != nil },
                set: { if !$0 { model.clearLaunchError() } }
            )
        ) {
            Button("ui.common.ok") { model.clearLaunchError() }
        } message: {
            Text(model.launchErrorMessage ?? L10n.string("ui.error.try_again_later"))
        }
        .onExitCommand {
            if ui.isNowPlayingPresented {
                ui.isNowPlayingPresented = false
            }
        }
    }

    private func nowPlayingLayer(
        isPresented: Bool,
        isRenderingActive: Bool
    ) -> some View {
        ZStack(alignment: .top) {
            DesktopNowPlayingBackdrop(
                artworkURL: model.player.currentSong?.album?.artworkURL,
                player: model.player,
                settings: model.settings,
                isActive: isRenderingActive
            )
            .ignoresSafeArea()

            DesktopNowPlayingWindow(
                isActive: isPresented,
                isRenderingActive: isRenderingActive
            )

            if isWindowFullScreen {
                HStack {
                    DesktopNowPlayingWindowControls(
                        close: { model.ui.isNowPlayingPresented = false },
                        openMiniPlayer: openMiniPlayer
                    )
                    Spacer()
                    DesktopNowPlayingVolumeControl()
                }
                .padding(.horizontal, 10)
                .padding(.top, 8)
            }
        }
        // The backdrop is a sibling of the white player content, so both
        // must inherit the player's dark appearance from their common root.
        .environment(\.colorScheme, .dark)
    }

    private func openMiniPlayer() {
        model.ui.isNowPlayingPresented = false
        Task { @MainActor in
            await Task.yield()
            openWindow(id: "mini-player")
            await DesktopMiniPlayerWindowCoordinator.bringToFrontAfterOpening()
        }
    }

    private func updateNowPlayingLifecycle(
        isPresented: Bool
    ) async {
        if isPresented {
            commitNowPlayingLayerMounted(true)
            guard await waitForNowPlayingTransition() else { return }
            guard model.ui.isNowPlayingPresented else { return }
            commitNowPlayingRenderingActivity(true)
            return
        }

        // Stop display-linked and geometry-driven work before the page starts
        // moving. The mounted layer stays around only to draw the exit frame.
        commitNowPlayingRenderingActivity(false)
        guard isNowPlayingLayerMounted else { return }
        guard await waitForNowPlayingTransition() else { return }
        guard !model.ui.isNowPlayingPresented else { return }
        commitNowPlayingLayerMounted(false)
    }

    private func waitForNowPlayingTransition() async -> Bool {
        if reduceMotion {
            await Task.yield()
        } else {
            do {
                try await Task.sleep(
                    for: DesktopPlayerMotion.nowPlayingContentDelay
                )
            } catch {
                return false
            }
        }
        return !Task.isCancelled
    }

    private func commitNowPlayingLayerMounted(_ isMounted: Bool) {
        guard isNowPlayingLayerMounted != isMounted else { return }
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            isNowPlayingLayerMounted = isMounted
        }
    }

    private func commitNowPlayingRenderingActivity(_ isActive: Bool) {
        guard isNowPlayingRenderingActive != isActive else { return }
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            isNowPlayingRenderingActive = isActive
        }
    }
}

struct DesktopTabPage: View {
    @Environment(DesktopAppModel.self) private var model
    let section: DesktopSection

    var body: some View {
        @Bindable var ui = model.ui

        NavigationStack(path: $ui.path) {
            DesktopSectionContentView(section: section)
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    DesktopTabBottomPlayerInset()
                }
                .navigationDestination(for: DesktopRoute.self) { route in
                    DesktopRouteView(route: route)
                        .safeAreaInset(edge: .bottom, spacing: 0) {
                            DesktopTabBottomPlayerInset()
                        }
                }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .toolbar(removing: .sidebarToggle)
        .onPreferenceChange(
            DesktopLoadingStatusPreferenceKey.self
        ) { message in
            model.ui.setContextualLoadingMessage(message, for: section)
        }
    }
}

private struct DesktopSheetView: View {
    let sheet: DesktopSheet

    var body: some View {
        switch sheet {
        case .onboarding:
            DesktopOnboardingDialog()
        case .account:
            DesktopAccountView()
        case .login:
            DesktopLoginView()
        case .recognition:
            DesktopSongRecognitionView()
        case .listenTogether:
            DesktopListenTogetherView()
        case .listenTogetherInvitation(let invitation):
            DesktopListenTogetherView(
                invitationText: invitation.invitationText
            )
        case .sleepTimer:
            DesktopSleepTimerView()
        case .beatNetDebug:
            DesktopBeatNetDebugView()
        }
    }
}

struct DesktopSectionContentView: View {
    @Environment(DesktopAppModel.self) private var model
    let section: DesktopSection

    var body: some View {
        switch section {
        case .search:
            DesktopSearchView()
        case .home:
            DesktopHomeView()
        case .discovery:
            DesktopDiscoveryView()
        case .radio:
            DesktopRadioView()
        case .localMusic:
            DesktopLocalMusicPage().navigationTitle(section.title)
        case .recent,
             .songs,
             .playlists,
             .albums,
             .artists,
             .podcasts,
             .downloads,
             .cloud:
            DesktopLibraryView(section: section)
        case .messages:
            DesktopMessagesView()
        }
    }
}
