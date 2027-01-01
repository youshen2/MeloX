import Observation

/// Lets other parts of the app open Settings at a specific page.
///
/// The Settings scene keeps its tab and page selection in view state, so a
/// request is published here and each level of the settings hierarchy moves
/// its own selection when it sees it.
@MainActor
@Observable
final class DesktopSettingsRoute {
    enum Destination: Equatable {
        case menuBarLyrics
    }

    static let shared = DesktopSettingsRoute()

    private(set) var destination: Destination?
    /// Bumped on every request so an already open Settings window reacts
    /// even when the destination is the same as last time.
    private(set) var requestID = 0

    func open(_ destination: Destination) {
        self.destination = destination
        requestID += 1
    }

    /// Called by the innermost page once it has shown the destination.
    func finish() {
        destination = nil
    }
}
