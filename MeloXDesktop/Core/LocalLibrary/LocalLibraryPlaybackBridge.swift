#if os(macOS) && canImport(TagLibSwift)
import Foundation

extension LocalLibraryRuntime {
    func source(_ playbackID: Int) async throws -> PlaybackSource? {
        guard let info = try await sourceInfo(playbackID) else { return nil }
        return PlaybackSource(url: info.url, bitrate: info.bitrate, format: info.url.pathExtension,
                              folderAccess: LocalMusicFolderAccess(info.access.url, retaining: info.access))
    }
}

#endif
