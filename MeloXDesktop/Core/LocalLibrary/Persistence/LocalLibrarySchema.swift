import Foundation
import SwiftData

nonisolated enum LocalLibrarySchemaV1: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(1, 0, 0) }
    static var models: [any PersistentModel.Type] { [TrackRecord.self, FolderRecord.self, LibraryInfo.self] }

    @Model nonisolated final class TrackRecord {
        @Attribute(.unique) var id: UUID
        @Attribute(.unique) var playbackID: Int64
        var folderID: UUID
        var relativePath: String
        var fileURL: URL
        var fileSize: Int64
        var fileModifiedAt: Date
        var fileIdentity: String?
        var title: String
        var artist: String?
        var albumArtist: String?
        var album: String?
        var genre: String?
        var year: Int?
        var trackNumber: Int?
        var discNumber: Int?
        var duration: Double
        var bitrate: Int?
        var sampleRate: Int?
        var bitDepth: Int?
        var channels: Int?
        var format: String
        var containerFormat: String
        var codec: String?
        var isPlayable: Bool
        var embeddedLyrics: String?
        var isCompilation: Bool
        var artworkHash: String?
        var artworkURL: URL?
        var customArtworkURL: URL?
        var sidecarFingerprint: String?
        var playCount: Int
        var skipCount: Int
        var rating: Int
        var dateAdded: Date
        var lastPlayedAt: Date?
        var metadataVersion: Int
        var revision: Int
        var availability: String
        init(_ track: LocalTrack) {
            id = track.id
            playbackID = track.playbackID
            folderID = track.folderID
            relativePath = track.relativePath
            fileURL = track.fileURL
            fileSize = track.fileSize
            fileModifiedAt = track.fileModifiedAt
            fileIdentity = track.fingerprint.identity
            title = track.metadata.title
            artist = track.metadata.artist
            albumArtist = track.metadata.albumArtist
            album = track.metadata.album
            genre = track.metadata.genre
            year = track.metadata.year
            trackNumber = track.metadata.trackNumber
            discNumber = track.metadata.discNumber
            duration = track.metadata.duration
            bitrate = track.metadata.bitrate
            sampleRate = track.metadata.sampleRate
            bitDepth = track.metadata.bitDepth
            channels = track.metadata.channels
            format = track.metadata.format
            containerFormat = track.metadata.containerFormat
            codec = track.metadata.codec
            isPlayable = track.metadata.isPlayable
            embeddedLyrics = track.metadata.embeddedLyrics
            isCompilation = track.metadata.isCompilation
            artworkHash = track.artworkHash
            artworkURL = track.artworkURL
            customArtworkURL = track.customArtworkURL
            sidecarFingerprint = track.sidecarFingerprint
            playCount = track.playCount
            skipCount = track.skipCount
            rating = track.rating
            dateAdded = track.dateAdded
            lastPlayedAt = track.lastPlayedAt
            metadataVersion = track.metadataVersion
            revision = track.revision
            availability = track.availability.rawValue
        }
        func apply(_ track: LocalTrack) {
            id = track.id
            playbackID = track.playbackID
            folderID = track.folderID
            relativePath = track.relativePath
            fileURL = track.fileURL
            fileSize = track.fileSize
            fileModifiedAt = track.fileModifiedAt
            fileIdentity = track.fingerprint.identity
            title = track.metadata.title
            artist = track.metadata.artist
            albumArtist = track.metadata.albumArtist
            album = track.metadata.album
            genre = track.metadata.genre
            year = track.metadata.year
            trackNumber = track.metadata.trackNumber
            discNumber = track.metadata.discNumber
            duration = track.metadata.duration
            bitrate = track.metadata.bitrate
            sampleRate = track.metadata.sampleRate
            bitDepth = track.metadata.bitDepth
            channels = track.metadata.channels
            format = track.metadata.format
            containerFormat = track.metadata.containerFormat
            codec = track.metadata.codec
            isPlayable = track.metadata.isPlayable
            embeddedLyrics = track.metadata.embeddedLyrics
            isCompilation = track.metadata.isCompilation
            artworkHash = track.artworkHash
            artworkURL = track.artworkURL
            customArtworkURL = track.customArtworkURL
            sidecarFingerprint = track.sidecarFingerprint
            playCount = track.playCount
            skipCount = track.skipCount
            rating = track.rating
            dateAdded = track.dateAdded
            lastPlayedAt = track.lastPlayedAt
            metadataVersion = track.metadataVersion
            revision = track.revision
            availability = track.availability.rawValue
        }
        func snapshot() throws -> LocalTrack {
            guard let state = LocalFileAvailability(rawValue: availability) else { throw LocalLibraryError.invalidState }
            let metadata = LocalAudioMetadata(title: title, artist: artist, albumArtist: albumArtist, album: album,
                genre: genre, year: year, trackNumber: trackNumber, discNumber: discNumber, duration: duration,
                bitrate: bitrate, sampleRate: sampleRate, bitDepth: bitDepth, channels: channels,
                format: format, containerFormat: containerFormat, codec: codec, isPlayable: isPlayable,
                embeddedLyrics: embeddedLyrics, isCompilation: isCompilation)
            return LocalTrack(id: id, playbackID: playbackID, folderID: folderID, relativePath: relativePath, fileURL: fileURL,
                fingerprint: LocalFileFingerprint(size: fileSize, modifiedAt: fileModifiedAt, identity: fileIdentity),
                metadata: metadata, artworkHash: artworkHash, artworkURL: artworkURL, customArtworkURL: customArtworkURL,
                sidecarFingerprint: sidecarFingerprint, playCount: playCount, skipCount: skipCount, rating: rating,
                dateAdded: dateAdded, lastPlayedAt: lastPlayedAt, availability: state, metadataVersion: metadataVersion,
                revision: revision)
        }
    }
    @Model nonisolated final class FolderRecord {
        @Attribute(.unique) var id: UUID
        var fileURL: URL
        var bookmarkData: Data?
        var kind: String
        var isReadOnly: Bool
        var isOffline: Bool
        var lastCompletedScan: Date?
        init(_ folder: LocalLibraryFolder) {
            id = folder.id; fileURL = folder.fileURL; bookmarkData = folder.bookmarkData; kind = folder.kind.rawValue
            isReadOnly = folder.isReadOnly; isOffline = folder.isOffline; lastCompletedScan = folder.lastCompletedScan
        }
        func apply(_ folder: LocalLibraryFolder) {
            fileURL = folder.fileURL; bookmarkData = folder.bookmarkData; kind = folder.kind.rawValue
            isReadOnly = folder.isReadOnly; isOffline = folder.isOffline; lastCompletedScan = folder.lastCompletedScan
        }
        func snapshot() throws -> LocalLibraryFolder {
            guard let folderKind = LocalFolderKind(rawValue: kind) else { throw LocalLibraryError.invalidState }
            return LocalLibraryFolder(id: id, fileURL: fileURL, bookmarkData: bookmarkData, kind: folderKind,
                isReadOnly: isReadOnly, isOffline: isOffline, lastCompletedScan: lastCompletedScan)
        }
    }
    @Model nonisolated final class LibraryInfo {
        @Attribute(.unique) var key: String
        var schemaVersion: Int
        var revision: Int
        var issueData: Data
        var migrationData: Data
        init() { key = "library"; schemaVersion = 1; revision = 0; issueData = Data("[]".utf8); migrationData = Data("[]".utf8) }
    }
}

nonisolated enum LocalLibrarySchemaV2: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(2, 0, 0) }
    static var models: [any PersistentModel.Type] { LocalLibrarySchemaV1.models + [SmartPlaylistRecord.self] }
    @Model nonisolated final class SmartPlaylistRecord {
        @Attribute(.unique) var id: UUID
        var data: Data
        init(_ playlist: LocalSmartPlaylist) throws { id = playlist.id; data = try JSONEncoder().encode(playlist) }
    }
}
nonisolated enum LocalLibrarySchemaV3: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(3, 0, 0) }
    static var models: [any PersistentModel.Type] { LocalLibrarySchemaV2.models + [UserContentRecord.self] }
    @Model nonisolated final class UserContentRecord {
        @Attribute(.unique) var key: String
        var data: Data
        init(_ content: LocalLibraryUserContent) throws { key = "user"; data = try JSONEncoder().encode(content) }
    }
}
nonisolated enum LocalLibraryMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [LocalLibrarySchemaV1.self, LocalLibrarySchemaV2.self, LocalLibrarySchemaV3.self] }
    static var stages: [MigrationStage] {
        [.lightweight(fromVersion: LocalLibrarySchemaV1.self, toVersion: LocalLibrarySchemaV2.self),
         .lightweight(fromVersion: LocalLibrarySchemaV2.self, toVersion: LocalLibrarySchemaV3.self)]
    }
}
