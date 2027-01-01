import AppKit
import SwiftUI

struct DesktopSongRecognitionView: View {
    @Environment(DesktopAppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var recognition = SongRecognitionStore()

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Text("ui.recognition.title")
                    .font(.headline)
                HStack {
                    if recognition.phase == .results {
                        Button("ui.recognition.restart", systemImage: "arrow.clockwise") {
                            startRecognition()
                        }
                        .labelStyle(.iconOnly)
                    }
                    Spacer()
                    Button("ui.common.close", systemImage: "xmark") { dismiss() }
                        .labelStyle(.iconOnly)
                        .keyboardShortcut(.cancelAction)
                }
                .buttonBorderShape(.circle)
            }
            .padding(.horizontal, 16)
            .frame(height: 54)

            Group {
                switch recognition.phase {
                case .ready, .noMatch:
                    readyView
                case .requestingPermission:
                    progressView(
                        recognition.audioSource.preparationTitle,
                        detail: recognition.audioSource.permissionMessage
                    )
                case .listening:
                    listeningView
                case .matching:
                    progressView(
                        L10n.string("ui.recognition.matching"),
                        detail: L10n.string("ui.recognition.matching_message")
                    )
                case .results:
                    resultList
                case .failed(let failure):
                    failureView(failure)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 448, height: 500)
        .tint(.red)
        .onDisappear { recognition.cancel() }
    }

    private var readyView: some View {
        SongRecognitionPanel(
            preferences: model.settings.songRecognition,
            sources: SongRecognitionAudioSource.allCases,
            isPlaying: model.player.isPlaying,
            noMatch: recognition.phase == .noMatch,
            start: startRecognition
        )
    }

    private var listeningView: some View {
        VStack(spacing: 12) {
            if recognition.isContinuous, !recognition.results.isEmpty {
                resultList
            } else {
                Spacer()
                RecognitionWaveform(listening: true)
                Text(
                    recognition.isContinuous
                        ? L10n.string("ui.recognition.continuous")
                        : L10n.string("ui.recognition.listening")
                )
                    .font(.title.bold())
                Text(
                    recognition.audioSource == .microphone
                        ? L10n.string("ui.desktop.recognition.listening_message")
                        : L10n.string("ui.desktop.recognition.listening_system_audio")
                )
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
                Spacer()
            }

            Button(
                recognition.isContinuous
                    ? L10n.string("ui.recognition.stop")
                    : L10n.string("ui.common.cancel"),
                role: .cancel
            ) {
                if recognition.isContinuous {
                    recognition.stopContinuousRecognition()
                } else {
                    recognition.cancel()
                }
            }
            .buttonStyle(.bordered)
            .padding(.bottom, 24)
        }
    }

    private var resultList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("ui.recognition.results")
                        .font(.title2.bold())
                    Spacer()
                    Text(L10n.format("ui.common.song_count", recognition.results.count))
                        .foregroundStyle(.secondary)
                }
                .padding(.bottom, 8)

                ForEach(Array(recognition.results.enumerated()), id: \.element.id) { index, result in
                    HStack(spacing: 12) {
                        Button {
                            play(result)
                        } label: {
                            HStack(spacing: 12) {
                                DesktopArtworkView(url: result.song.album?.artworkURL, cornerRadius: 7)
                                    .frame(width: 48, height: 48)
                                VStack(alignment: .leading, spacing: 4) {
                                    result.song.markedTitle.font(.headline).lineLimit(1)
                                    Text(L10n.joined(
                                        [result.song.artistText, result.song.album?.name ?? ""],
                                        separatorKey: "ui.common.title_detail_separator"
                                    ))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                }
                                Spacer()
                                Image(systemName: "play.fill").foregroundStyle(.red)
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("ui.recognition.play_from_match_hint")

                        let favorite = model.library.contains(song: result.song)
                        Button {
                            model.library.toggle(song: result.song)
                        } label: {
                            Image(systemName: favorite ? "heart.fill" : "heart")
                                .frame(width: 24, height: 24)
                        }
                        .buttonStyle(.borderless)
                        .foregroundStyle(favorite ? .red : .secondary)
                        .accessibilityLabel(Text(favorite ? "ui.common.unfavorite" : "ui.common.favorite"))
                    }
                    .padding(.vertical, 8)
                    if index < recognition.results.count - 1 { Divider() }
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
    }

    private func failureView(_ failure: SongRecognitionFailure) -> some View {
        ContentUnavailableView {
            Label("ui.recognition.failed", systemImage: "exclamationmark.triangle")
        } description: {
            Text(failure.message)
        } actions: {
            if failure.opensSystemSettings {
                Button(recognition.audioSource.settingsTitle, systemImage: "gear") {
                    if let url = recognition.audioSource.settingsURL {
                        NSWorkspace.shared.open(url)
                    }
                }
                .buttonStyle(.borderedProminent)
            }
            Button("ui.common.retry", systemImage: "arrow.clockwise") { startRecognition() }
                .buttonStyle(.bordered)
        }
    }

    private func progressView(_ title: String, detail: String) -> some View {
        VStack(spacing: 16) {
            ProgressView().controlSize(.large)
            Text(title).font(.headline)
            Text(detail)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("ui.common.cancel", role: .cancel) { recognition.cancel() }
        }
        .padding(36)
    }

    private func startRecognition() {
        let settings = model.settings.songRecognition
        if settings.audioSource == .microphone, model.player.isPlaying {
            model.player.togglePlayback()
        }
        recognition.start(api: model.api, duration: settings.duration, source: settings.audioSource)
    }

    private func play(_ result: SongRecognitionResult) {
        recognition.prepareForResultPlayback()
        Task {
            await model.player.play(
                result.song,
                in: recognition.results.map(\.song),
                startAt: result.playbackPosition
            )
        }
    }
}
