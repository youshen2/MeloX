import Foundation

#if os(watchOS)
typealias ShuffleClient = WatchNeteaseClient
#else
typealias ShuffleClient = NeteaseDirectClient

extension Song {
    var cloudShuffleID: Int? {
        id > 0 && musicSource == nil && !isPodcastProgram ? id : nil
    }
}
#endif

private struct SongVectors: Decodable {
    struct Payload: Decodable {
        struct Entry: Decodable { let songId: Int }
        let songVectorList: [Entry]
    }
    let data: Payload
}

/// The vector endpoint can return nearly identical openings across requests.
/// Preserve the server's circular order and advance past recently heard songs.
@MainActor
final class CloudShuffle {
    private let defaults: UserDefaults
    private let historyKey = "playback.recentShuffleStarts"
    private var recent: [Int]
    private var request: UUID?
    var isPending: Bool { request != nil }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        recent = defaults.array(forKey: historyKey) as? [Int] ?? []
    }

    func remember(_ id: Int?) {
        guard let id, recent.last != id else { return }
        recent.removeAll { $0 == id }
        recent = Array(recent.suffix(19)) + [id]
        defaults.set(recent, forKey: historyKey)
    }

    func cancel() { request = nil }

    /// - Parameter exclusive: when true the call owns the single request token, so a
    ///   newer `order` cancels it and `cancel()` cancels it. Background work that
    ///   only wants a suggestion must pass false, otherwise it steals the token
    ///   from a user-initiated request and makes that tap silently do nothing.
    func order(
        for ids: [Int?],
        keeping current: Int? = nil,
        client: ShuffleClient,
        exclusive: Bool = true
    ) async throws -> [Int] {
        let token = UUID()
        if exclusive { request = token }
        defer { if exclusive, request == token { request = nil } }

        let available = ids.indices.filter { $0 != current }
        let online = available.filter { ids[$0] != nil }
        var cloud = online
        if online.count > 1 {
            let requested = online.compactMap { ids[$0] }
            let response: SongVectors
            do {
                response = try await client.eapi(
                    "/api/playmode/song/vector/get",
                    data: ["ids": requested.map(String.init).joined(separator: ",")],
                    authenticated: true
                )
            } catch {
                if exclusive {
                    guard request == token, !Task.isCancelled else { throw CancellationError() }
                } else {
                    try Task.checkCancellation()
                }
                throw error
            }
            if exclusive {
                guard request == token, !Task.isCancelled else { throw CancellationError() }
            } else {
                try Task.checkCancellation()
            }
            let returned = response.data.songVectorList.map(\.songId)
            cloud = try Self.cloudIndices(ids: ids, online: online, returned: returned, recent: recent)
        }

        // Only files, plugin tracks and non-song items lack a NetEase song ID.
        var offline = available.filter { ids[$0] == nil }.shuffled().makeIterator()
        var remote = cloud.makeIterator()
        let order = available.compactMap { ids[$0] == nil ? offline.next() : remote.next() }
        return current.map { [$0] + order } ?? order
    }

    static func cloudIndices(ids: [Int?], online: [Int], returned: [Int], recent: [Int]) throws -> [Int] {
        // Repeated IDs represent separate queue entries. Ignore unrelated response IDs.
        var positions = Dictionary(grouping: online.reversed(), by: { ids[$0]! })
        var indices: [Int] = []
        for id in returned {
            if let index = positions[id]?.popLast() { indices.append(index) }
        }
        guard !indices.isEmpty else { throw URLError(.cannotParseResponse) }
        if indices.count < online.count {
            let included = Set(indices)
            indices += online.filter { !included.contains($0) }
        }

        let avoided = Set(recent.suffix(min(recent.count, indices.count - 1)))
        guard !avoided.isEmpty else { return indices }
        let window = min(5, indices.count - avoided.count)
        var bestStart = 0
        var longestRun = 0
        var run = 0
        for offset in 0..<(indices.count + window - 1) {
            let id = ids[indices[offset % indices.count]]!
            run = avoided.contains(id) ? 0 : run + 1
            if run > longestRun {
                longestRun = run
                bestStart = offset + 1 - run
                if run == window { break }
            }
        }
        return Array(indices[bestStart...] + indices[..<bestStart])
    }
}
