import SwiftUI

struct SongRecognitionPanel: View {
    @Bindable var preferences: SongRecognitionPreferences
    let sources: [SongRecognitionAudioSource]
    let isPlaying: Bool
    let noMatch: Bool
    let start: () -> Void

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(spacing: 0) {
                    Spacer(minLength: 12)
                    Button(action: start) {
                        VStack(spacing: 8) {
                            RecognitionWaveform()
                            Text(noMatch ? "ui.recognition.try_again" : "ui.recognition.start")
                                .font(.title3.weight(.semibold))
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    #if os(macOS)
                    .keyboardShortcut(.defaultAction)
                    #endif

                    if noMatch {
                        Text("ui.recognition.no_match")
                            .foregroundStyle(.secondary)
                            .padding(.top, 6)
                    }

                    Spacer(minLength: 24)
                    options
                    VStack(spacing: 6) {
                        if preferences.audioSource != .microphone {
                            Text(preferences.audioSource.detail)
                        } else if isPlaying {
                            Text("ui.recognition.pauses_playback")
                        }
                        Text("ui.recognition.privacy")
                    }
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 8)
                    .padding(.top, 14)
                    Spacer(minLength: 20)
                }
                .frame(maxWidth: 400, minHeight: geometry.size.height)
                .padding(.horizontal, 24)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private var options: some View {
        VStack(spacing: 0) {
            option("ui.recognition.source", icon: preferences.audioSource.systemImage,
                   value: preferences.audioSource.title) {
                Picker("ui.recognition.source", selection: $preferences.audioSource) {
                    ForEach(sources) { source in
                        Label(source.title, systemImage: source.systemImage).tag(source)
                    }
                }
                .pickerStyle(.inline)
            }
            Divider().padding(.leading, 46)
            option("ui.common.duration", icon: "timer", value: preferences.duration.title) {
                Picker("ui.common.duration", selection: $preferences.duration) {
                    ForEach(SongRecognitionDuration.allCases) { duration in
                        Text(duration.isContinuous ? duration.title : L10n.joined(
                            [duration.title, duration.detail], separatorKey: "ui.common.metadata_separator"
                        )).tag(duration)
                    }
                }
                .pickerStyle(.inline)
            }
        }
        .background(.primary.opacity(0.045), in: .rect(cornerRadius: 16))
    }

    private func option<Content: View>(
        _ title: LocalizedStringKey, icon: String, value: String,
        @ViewBuilder choices: () -> Content
    ) -> some View {
        Menu(content: choices) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .foregroundStyle(.red)
                    .frame(width: 20)
                    .accessibilityHidden(true)
                ViewThatFits(in: .horizontal) {
                    HStack {
                        Text(title)
                        Spacer(minLength: 8)
                        Text(value).foregroundStyle(.secondary)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title)
                        Text(value).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(minHeight: 48)
            .contentShape(.rect)
        }
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        #if os(macOS)
        .menuStyle(.button)
        #endif
        .accessibilityLabel(Text(title))
        .accessibilityValue(value)
    }
}

struct RecognitionWaveform: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var listening = false

    var body: some View {
        ZStack {
            ForEach(0..<3) { ring in
                Circle()
                    .stroke(.red.opacity(0.18 - Double(ring) * 0.05), lineWidth: 1)
                    .padding(CGFloat(ring) * -13 - 12)
            }
            Circle()
                .fill(LinearGradient(
                    colors: [Color(red: 1, green: 0.36, blue: 0.35),
                             Color(red: 0.91, green: 0.06, blue: 0.27)],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                ))
                .shadow(color: .red.opacity(0.24), radius: 15, y: 7)
            Image(systemName: "waveform")
                .font(.system(size: 46, weight: .semibold))
                .foregroundStyle(.white)
                .symbolEffect(.variableColor.iterative, options: .repeating.speed(1.2),
                              isActive: listening && !reduceMotion)
        }
        .frame(width: 112, height: 112)
        .padding(40)
        .accessibilityHidden(true)
    }
}
