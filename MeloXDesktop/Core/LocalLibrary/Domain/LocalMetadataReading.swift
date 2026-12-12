import Foundation

nonisolated struct LocalMetadataRead: Sendable {
    var metadata: LocalAudioMetadata
    var embeddedArtwork: Data?
}
nonisolated protocol LocalMetadataReading: Sendable {
    func read(_ url: URL) async throws -> LocalMetadataRead
}
