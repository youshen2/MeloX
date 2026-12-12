import AVFoundation

enum AudioPlaybackMixMode: Equatable {
    case exclusive
    case mixWithOthers
}

@MainActor
enum AudioPlaybackSessionConfigurator {
    /// When on, the playback session stays mixable so other apps do not interrupt it.
    static var preferredMixMode: AudioPlaybackMixMode = .exclusive

    private(set) static var isApplyingConfiguration = false

    /// `AVAudioSession` exposes no read-only "is active" property, so the result of the
    /// last successful `setActive(true)` is remembered here. It is dropped whenever
    /// something outside this type can have deactivated or reconfigured the session.
    private static var hasActivatedSession = false
    private static var isObservingSession = false
    private static var notificationObservers: [NSObjectProtocol] = []

    static func activate() throws {
        installSessionObserversIfNeeded()
        let session = AVAudioSession.sharedInstance()
        if session.category == .playAndRecord {
            // Another component owns the session and decides when playback gets it back.
            hasActivatedSession = false
            return
        }

        let options: AVAudioSession.CategoryOptions =
            preferredMixMode == .mixWithOthers ? [.mixWithOthers] : []
        let needsCategory =
            session.category != .playback
            || session.mode != .default
            || session.categoryOptions != options
        let needsMultichannel = !session.supportsMultichannelContent
        let needsRouteDisconnect = !session.prefersInterruptionOnRouteDisconnect

        // Already in the target state: no system call, so nothing can post the
        // interruption notifications that `isApplyingConfiguration` exists to absorb.
        guard needsCategory || needsMultichannel || needsRouteDisconnect || !hasActivatedSession else {
            return
        }

        isApplyingConfiguration = true
        defer { isApplyingConfiguration = false }

        if needsCategory {
            // Whoever moved the category away may also have deactivated the session.
            hasActivatedSession = false
            try session.setCategory(
                .playback,
                mode: .default,
                options: options
            )
        }
        if needsMultichannel {
            try? session.setSupportsMultichannelContent(true)
        }
        if needsRouteDisconnect {
            try session.setPrefersInterruptionOnRouteDisconnect(true)
        }
        if !hasActivatedSession {
            try session.setActive(true)
        }
        hasActivatedSession = true
    }

    private static func installSessionObserversIfNeeded() {
        guard !isObservingSession else { return }
        isObservingSession = true
        let center = NotificationCenter.default
        let session = AVAudioSession.sharedInstance()
        let names: [Notification.Name] = [
            AVAudioSession.interruptionNotification,
            AVAudioSession.routeChangeNotification,
            AVAudioSession.mediaServicesWereLostNotification,
            AVAudioSession.mediaServicesWereResetNotification
        ]
        for name in names {
            notificationObservers.append(
                center.addObserver(forName: name, object: session, queue: .main) { _ in
                    MainActor.assumeIsolated { hasActivatedSession = false }
                }
            )
        }
    }
}
