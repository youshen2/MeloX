import Foundation

/// Only display metadata is shared. The app owns the queue, account and audio engine.
nonisolated struct PlaybackWidgetStore: Sendable {
    let directory: URL?

    static func appGroupIdentifier(bundleIdentifier: String) -> String {
        let extensionSuffix = ".LyricsWidget"
        let appIdentifier = bundleIdentifier.hasSuffix(extensionSuffix)
            ? String(bundleIdentifier.dropLast(extensionSuffix.count))
            : bundleIdentifier
        return "group.\(appIdentifier)"
    }

    init() {
        let identifier = Self.appGroupIdentifier(
            bundleIdentifier: Bundle.main.bundleIdentifier ?? "azki.moye.MeloX"
        )
        directory = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: identifier
        )?.appendingPathComponent("PlaybackWidget", isDirectory: true)
    }

    init(directory: URL?) {
        self.directory = directory
    }

    func load() -> PlaybackWidgetState {
        guard let directory,
              let data = try? Data(contentsOf: directory.appendingPathComponent("state.json")),
              let state = try? JSONDecoder().decode(PlaybackWidgetState.self, from: data) else {
            return .empty
        }
        return state
    }

    func save(_ state: PlaybackWidgetState) throws {
        guard let directory else { throw CocoaError(.fileNoSuchFile) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(state)
        try data.write(to: directory.appendingPathComponent("state.json"), options: .atomic)
    }
}
