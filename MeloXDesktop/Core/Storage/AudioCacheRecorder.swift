import AudioStreaming
import Foundation

// The streaming delegate serializes calls per request. Only complete responses
// are usable as local files. Range probes, interrupted streams and seeks are not.
nonisolated final class AudioCacheRecorder: AudioStreamRecorder {
    private let entry: MediaDiskCache.Entry
    private let expected: Int64
    private let temporary: URL
    private var handle: FileHandle?
    private var written: Int64 = 0
    private var submitted = false

    init?(_ response: HTTPURLResponse, entry: MediaDiskCache.Entry) {
        expected = response.expectedContentLength
        guard expected > 0, entry.limit == 0 || expected <= entry.limit,
              response.statusCode == 200 || (response.statusCode == 206 &&
                response.value(forHTTPHeaderField: "Content-Range") == "bytes 0-\(expected - 1)/\(expected)"),
              response.mimeType?.hasPrefix("text/") != true else { return nil }
        self.entry = entry
        temporary = entry.url.deletingLastPathComponent().appendingPathComponent(".stream-\(UUID())")
        guard FileManager.default.createFile(atPath: temporary.path, contents: nil),
              let file = try? FileHandle(forWritingTo: temporary) else { return nil }
        handle = file
    }

    deinit {
        if !submitted { try? FileManager.default.removeItem(at: temporary) }
    }

    func append(_ data: Data) {
        guard let handle else { return }
        do {
            try handle.write(contentsOf: data)
            written += Int64(data.count)
        } catch { self.handle = nil }
    }

    func finish() {
        guard let handle, written == expected else { return }
        do { try handle.close() } catch { return }
        submitted = true
        Task { [temporary, written, entry] in
            await MediaDiskCache.audio.finish(temporary, size: written, for: entry)
        }
    }
}
