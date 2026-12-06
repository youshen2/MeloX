import AVFoundation

@MainActor
enum AudioSpatializationPolicy {
    static func apply(_ mode: SpatialAudioMode, to deck: AudioPlaybackDeck) {
        let formats: AVAudioSpatializationFormats = switch mode {
        case .automatic: .monoStereoAndMultichannel
        case .multichannelOnly: .multichannel
        case .disabled: []
        }
        deck.setSpatializationFormats(formats)
    }
}
