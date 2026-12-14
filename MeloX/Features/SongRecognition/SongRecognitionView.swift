import SwiftUI
import UIKit

struct SongRecognitionView: View {
    @Environment(\.openURL) private var openURL
    @Environment(NeteaseAPI.self) private var api
    @Environment(PlayerStore.self) private var player
    @Environment(LibraryStore.self) private var library
    @Environment(AppSettings.self) private var settings

    @State private var recognition = SongRecognitionStore()

    var body: some View {
        Group {
            switch recognition.phase {
            case .ready, .noMatch:
                readyView
            case .requestingPermission:
                progressView(
                    title: recognition.audioSource.preparationTitle,
                    description: recognition.audioSource.permissionMessage
                )
            case .listening:
                if recognition.isContinuous, !recognition.results.isEmpty {
                    continuousListeningView
                } else {
                    listeningView
                }
            case .matching:
                progressView(
                    title: L10n.string("ui.recognition.matching"),
                    description: L10n.string("ui.recognition.matching_message")
                )
            case .results:
                resultsView
            case .failed(let failure):
                failureView(failure)
            }
        }
        .navigationTitle("ui.recognition.title")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if recognition.phase == .results {
                ToolbarItem(placement: .primaryAction) {
                    Button(
                        "ui.recognition.restart",
                        systemImage: "arrow.clockwise",
                        action: startRecognition
                    )
                }
            }
        }
        .alert(
            "ui.error.favorite_failed",
            isPresented: Binding(
                get: { library.errorMessage != nil },
                set: { if !$0 { library.clearError() } }
            )
        ) {
            Button("ui.common.ok", role: .cancel) {
                library.clearError()
            }
        } message: {
            Text(library.errorMessage ?? L10n.string("ui.common.unknown_error"))
        }
        .onDisappear {
            recognition.cancel()
        }
    }

    private var readyView: some View {
        SongRecognitionPanel(
            preferences: settings.songRecognition,
            sources: SongRecognitionAudioSource.availableCases,
            isPlaying: player.isPlaying,
            noMatch: recognition.phase == .noMatch,
            start: startRecognition
        )
    }

    private var listeningView: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(spacing: 16) {
                    RecognitionWaveform(listening: true)
                    Text(recognition.isContinuous ? "ui.recognition.continuous" : "ui.recognition.listening")
                        .font(.title2.bold())
                    Text(listeningDetail)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    stopButton
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: 400)
                .padding()
                .frame(maxWidth: .infinity, minHeight: geometry.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private var listeningDetail: String {
        if recognition.isContinuous { return L10n.string("ui.recognition.continuous_message") }
        if recognition.audioSource != .microphone { return recognition.audioSource.detail }
        return L10n.format("ui.recognition.listening_message", settings.songRecognition.duration.title)
    }

    private var stopButton: some View {
        Button(recognition.isContinuous ? "ui.recognition.stop" : "ui.common.cancel", role: .cancel) {
            if recognition.isContinuous {
                recognition.stopContinuousRecognition()
            } else {
                recognition.cancel()
            }
        }
        .buttonStyle(.bordered)
    }

    private var continuousListeningView: some View {
        VStack(spacing: 0) {
            HStack {
                Label("ui.recognition.continuous", systemImage: "waveform")
                    .font(.headline)
                Spacer()
                stopButton
            }
            .padding()
            resultsView
        }
    }

    private var resultsView: some View {
        List {
            Section("ui.recognition.results") {
                ForEach(recognition.results) { result in
                    recognitionResultRow(result)
                }
            }
        }
        .listStyle(.plain)
    }

    private func recognitionResultRow(
        _ result: SongRecognitionResult
    ) -> some View {
        Button {
            play(result)
        } label: {
            TrackRowView(
                song: result.song,
                showsArtwork: true
            )
        }
        .buttonStyle(.plain)
        .swipeActions(edge: .trailing) {
            Button {
                library.toggle(song: result.song)
            } label: {
                Label(
                    library.contains(song: result.song)
                        ? L10n.string("ui.common.unfavorite")
                        : L10n.string("ui.common.favorite"),
                    systemImage:
                        library.contains(song: result.song)
                            ? "heart.slash"
                            : "heart"
                )
            }
            .tint(.pink)
        }
        .accessibilityHint("ui.recognition.play_from_match_hint")
    }

    private func failureView(
        _ failure: SongRecognitionFailure
    ) -> some View {
        ContentUnavailableView {
            Label(
                "ui.recognition.failed",
                systemImage: "exclamationmark.triangle"
            )
        } description: {
            Text(failure.message)
        } actions: {
            if failure.opensSystemSettings,
               let settingsURL = URL(
                   string: UIApplication.openSettingsURLString
               ) {
                Button("ui.common.open_system_settings", systemImage: "gear") {
                    openURL(settingsURL)
                }
                .buttonStyle(.borderedProminent)

                Button(
                    "ui.common.retry",
                    systemImage: "arrow.clockwise",
                    action: startRecognition
                )
                .buttonStyle(.bordered)
            } else {
                Button(
                    "ui.common.retry",
                    systemImage: "arrow.clockwise",
                    action: startRecognition
                )
                .buttonStyle(.borderedProminent)
            }
        }
    }

    private func progressView(
        title: String,
        description: String
    ) -> some View {
        VStack(spacing: 16) {
            ProgressView()
                .controlSize(.large)
            Text(title)
                .font(.headline)
            Text(description)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            Button("ui.common.cancel", role: .cancel) {
                recognition.cancel()
            }
            .buttonStyle(.bordered)
            .padding(.top, 4)
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func play(_ result: SongRecognitionResult) {
        recognition.prepareForResultPlayback()
        Task {
            await player.play(
                result.song,
                in: recognition.results.map(\.song),
                startAt: result.playbackPosition
            )
        }
    }

    private func startRecognition() {
        if settings.songRecognition.audioSource == .microphone, player.isPlaying {
            player.togglePlayback()
        }
        recognition.start(
            api: api,
            duration: settings.songRecognition.duration,
            source: settings.songRecognition.audioSource
        )
    }
}
