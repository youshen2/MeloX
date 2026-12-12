import Foundation
import AVFoundation
import CoreMedia
import AudioToolbox
import TagLibSwift

nonisolated struct TagLibMetadataReader: LocalMetadataReading {
    func read(_ url: URL) async throws -> LocalMetadataRead {
        // The entire C++ handle lifetime is synchronous inside one background task.
        var result = try await Task.detached(priority: .utility) {
            try autoreleasepool { try Self.readTags(url) }
        }.value
        try Task.checkCancellation()
        let asset = AVURLAsset(url: url)
        result.metadata.isPlayable = (try? await asset.load(.isPlayable)) ?? false
        if ["m4a", "mp4", "alac"].contains(url.pathExtension.lowercased()),
           let track = try? await asset.loadTracks(withMediaType: .audio).first,
           let descriptions = try? await track.load(.formatDescriptions), let first = descriptions.first {
            switch CMFormatDescriptionGetMediaSubType(first) {
            case kAudioFormatAppleLossless: result.metadata.codec = "ALAC"; result.metadata.format = "ALAC"
            case kAudioFormatMPEG4AAC, kAudioFormatMPEG4AAC_HE, kAudioFormatMPEG4AAC_HE_V2:
                result.metadata.codec = "AAC"; result.metadata.format = "AAC"
            default: break
            }
        }
        return result
    }
    private static func readTags(_ url: URL) throws -> LocalMetadataRead {
        guard let file = TagLibSwift.AudioFile(path: url.path), file.isValid,
              let audio = file.audioProperties, audio.lengthInMilliseconds > 0 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let properties = file.properties
        func text(_ keys: [String]) -> String? {
            for key in keys {
                if let value = properties[key]?.first?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty { return value }
            }
            return nil
        }
        func ordinal(_ keys: [String]) -> Int? {
            guard let raw = text(keys)?.split(separator: "/").first,
                  let number = Int(raw.trimmingCharacters(in: .whitespaces)), number > 0 else { return nil }
            return number
        }
        let ext = url.pathExtension.lowercased()
        let date = text(["DATE", "YEAR", "ORIGINALDATE"])
        let year = date.flatMap(LocalLibraryTagValues.year)
        var metadata = LocalAudioMetadata(
            title: text(["TITLE"]) ?? url.deletingPathExtension().lastPathComponent,
            artist: text(["ARTIST"]), albumArtist: text(["ALBUMARTIST", "ALBUM ARTIST", "ALBUM_ARTIST"]),
            album: text(["ALBUM"]), genre: text(["GENRE"]), year: year,
            trackNumber: ordinal(["TRACKNUMBER", "TRACK"]), discNumber: ordinal(["DISCNUMBER", "DISC"]),
            duration: Double(audio.lengthInMilliseconds) / 1_000,
            bitrate: audio.bitrate > 0 ? audio.bitrate * 1_000 : nil,
            sampleRate: audio.sampleRate > 0 ? audio.sampleRate : nil, bitDepth: audio.bitsPerSample,
            channels: audio.channels > 0 ? audio.channels : nil,
            format: ext.uppercased(), containerFormat: ext.uppercased(), codec: nil, isPlayable: false,
            embeddedLyrics: text(["LYRICS", "UNSYNCEDLYRICS", "USLT"]))
        metadata.isCompilation = ["1", "true"].contains(text(["COMPILATION"])?.lowercased() ?? "")
        let pictures = file.pictures
        let picture = pictures.first { $0.pictureType == .frontCover } ?? pictures.first
        let bytes = picture?.data
        let data = bytes.flatMap { $0.count <= 32_000_000 ? $0 : nil }
        return LocalMetadataRead(metadata: metadata, embeddedArtwork: data)
    }
}
