import SwiftUI

struct DesktopRootView: View {
    @Environment(DesktopAppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isNowPlayingLayerMounted = false
    @State private var isPlayerInPlace = false
    @State private var isNowPlayingRenderingActive = false
    @State private var isWindowFullScreen = false
    @State private var isContentVisible = true

    var body: some View {
        @Bindable var ui = model.ui

        ZStack {
            if isContentVisible {
                HStack(spacing: 0) {
                    DesktopSidebar()
                        .frame(minWidth: 0, maxWidth: .infinity)

                    if let selection = ui.inspector {
                        DesktopPlayerSidePanel(selection: selection)
                            .frame(width: DesktopMainWindowMetrics.playerSidePanelWidth)
                            .transition(.identity)
                    }
                }
            }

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
                    // Move the opaque backdrop and foreground as one surface.
                    .compositingGroup()
                    .offset(y: isPlayerInPlace ? 0 : proxy.size.height)
                    .allowsHitTesting(ui.isNowPlayingPresented)
                    .accessibilityHidden(!ui.isNowPlayingPresented)
                    .transition(.identity)
                }
            }
            .ignoresSafeArea(.container, edges: .top)
            .zIndex(1)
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
                    isPresented: isNowPlayingRenderingActive && !isWindowFullScreen,
                    close: {
                        model.ui.isNowPlayingPresented = false
                    },
                    openMiniPlayer: openMiniPlayer
                )

                DesktopNowPlayingTrailingAccessoryInstaller(
                    isPresented: isNowPlayingRenderingActive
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
        .task(id: model.player.currentSong?.album?.artworkURL) {
            // Reuse the small palette artwork for the first frame while the
            // full backdrop texture and warp field are being prepared.
            guard model.settings.playerBackgroundStyle == .appleMusicBackdrop,
                  let artwork = model.player.currentSong?.album?.artworkURL else { return }
            _ = await ArtworkAccentColorProvider.shared.detailAssets(for: artwork)
        }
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

            if isWindowFullScreen && isRenderingActive {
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

    private func updateNowPlayingLifecycle(isPresented: Bool) async {
        // Mount before animating so a rapid close/reopen can reverse in place.
        if isPresented {
            isNowPlayingLayerMounted = true
            await Task.yield()
        } else {
            guard isNowPlayingLayerMounted else { return }
            isNowPlayingRenderingActive = false
        }
        guard !Task.isCancelled, model.ui.isNowPlayingPresented == isPresented else { return }
        withAnimation(reduceMotion ? nil : DesktopPlayerMotion.nowPlayingPresentation) {
            isPlayerInPlace = isPresented
        }

        // The player contains continuously animated views. Its controls and
        // lyrics must not depend on the entire animation transaction completing.
        // The presentation task is cancelled when the user reverses direction.
        if !reduceMotion {
            do {
                try await Task.sleep(for: .seconds(DesktopPlayerMotion.presentationDuration))
            } catch { return }
        }
        guard !Task.isCancelled, model.ui.isNowPlayingPresented == isPresented else { return }
        isNowPlayingRenderingActive = isPresented
        isNowPlayingLayerMounted = isPresented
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
