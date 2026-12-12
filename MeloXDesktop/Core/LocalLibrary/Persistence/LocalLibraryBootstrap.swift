import Foundation

/// Phase 1 assembly. The current UI stays on the verified legacy facade until formal integration checks pass.
nonisolated enum LocalLibraryBootstrap {
    static func prepare(directory: URL, legacyDirectory: URL) async throws -> (LocalLibraryStore, LocalLibraryScanner) {
        let store = try await LocalLibraryDatabase.open(at: directory)
        _ = try await LocalLibraryLegacyMigration.migrate(from: legacyDirectory, into: store,
            backupDirectory: directory.appending(path: "MigrationBackups"))
        let scanner = LocalLibraryScanner(store: store, reader: TagLibMetadataReader(), artworkDirectory: directory.appending(path: "Artwork"))
        return (store, scanner)
    }
}
