import Foundation

@MainActor
final class LyricsService {
    private enum FetchEvent: Sendable {
        case selectionDeadline
        case amll(String)
        case netease(NeteaseLyricPayload)
        case qqMusic(QQLyricPayload)
    }

    private struct CacheKey: Hashable {
        let song: LyricsSongMetadata
        let preference: LyricSourcePreference
        let usesAMLL: Bool
        let usesQQMusic: Bool
        let customSource: CustomLyricsSource?
    }

    private let api: NeteaseAPI
    private let library: LibraryStore
    private let settings: AppSettings
    private let amllClient: AMLLLyricsClient
    private let qqMusicClient: QQMusicLyricsClient
    private var cache: [CacheKey: ResolvedLyrics] = [:]
    private var prefetchTask: Task<Void, Never>?
    private var prefetchKey: CacheKey?
    private var retryAfter: ContinuousClock.Instant?
    private var cacheOrder: [CacheKey] = []

    init(
        api: NeteaseAPI,
        settings: AppSettings,
        library: LibraryStore,
        amllClient: AMLLLyricsClient = AMLLLyricsClient(),
        qqMusicClient: QQMusicLyricsClient = QQMusicLyricsClient()
    ) {
        self.api = api
        self.library = library
        self.settings = settings
        self.amllClient = amllClient
        self.qqMusicClient = qqMusicClient
    }

    func prefetch(_ song: Song) {
        // Local files and cloud uploads check embedded lyrics outside this cache.
        guard !song.isCloudUpload, !LocalMusicLibrary.identifiers.contains(song.id) else { return }
        let metadata = LyricsSongMetadata(song: song)
        let key = makeCacheKey(for: metadata)
        if key == prefetchKey {
            if prefetchTask != nil { return }
            if let retryAfter, .now < retryAfter { return }
        }
        guard cache[key] == nil else { return }
        prefetchKey = key
        retryAfter = nil
        prefetchTask?.cancel()
        prefetchTask = Task(priority: .utility) { [weak self] in
            guard !Task.isCancelled, let self else { return }
            _ = try? await load(for: metadata, prefetching: true) { _ in }
            guard !Task.isCancelled, prefetchKey == key else { return }
            prefetchTask = nil
            if cache[key] == nil { retryAfter = .now.advanced(by: .seconds(5)) }
        }
    }

    private func makeCacheKey(for song: LyricsSongMetadata) -> CacheKey {
        let preference = settings.lyricsSourcePreference
        let usesAMLL = song.id > 0 && preference.usesSource(
            .amll,
            enabledInAuto: settings.lyricsAMLLSourceEnabled
        )
        let usesQQMusic = preference.usesSource(
            .qqMusic,
            enabledInAuto: settings.lyricsQQMusicSourceEnabled
        )
        return CacheKey(
            song: song,
            preference: preference,
            usesAMLL: usesAMLL,
            usesQQMusic: usesQQMusic,
            customSource: preference == .custom ? settings.customLyrics.selected : nil
        )
    }

    func load(
        for song: LyricsSongMetadata,
        prefetching: Bool = false,
        onUpdate: @MainActor (ResolvedLyrics) -> Void
    ) async throws -> ResolvedLyrics {
        if LocalMusicLibrary.identifiers.contains(song.id) {
            let local = try? await LocalMusicLibrary.shared.localLyrics(for: song.id)
            try Task.checkCancellation()
            if let local {
                onUpdate(local)
                return local
            }
        }
        let cacheKey = makeCacheKey(for: song)
        let preference = cacheKey.preference
        if song.isCloudUpload, song.id > 0, library.isLoggedIn,
           preference == .automatic || preference == .netease {
            let embedded = try? await api.cloudLyrics(songID: song.id, userID: library.profile?.id)
            try Task.checkCancellation()
            if let embedded {
                onUpdate(embedded)
                return embedded
            }
        }
        if !prefetching, cacheKey == prefetchKey, let task = prefetchTask {
            // Transfer ownership so preparing the following track cannot cancel this one.
            prefetchTask = nil
            prefetchKey = nil
            await task.value
            try Task.checkCancellation()
        }
        let usesAMLL = cacheKey.usesAMLL
        let usesQQMusic = cacheKey.usesQQMusic
        if preference == .custom {
            guard let source = cacheKey.customSource else { throw URLError(.badURL) }
            if let cached = cache[cacheKey] { return cached }
            let resolved = try await CustomLyricsClient.load(source, for: song)
            store(resolved, for: cacheKey)
            onUpdate(resolved)
            return resolved
        }
        if let cached = cache[cacheKey] {
            #if DEBUG
            print("[Lyrics] song=\(song.id) cache=\(cached.quality)")
            #endif
            return cached
        }
        var first: ResolvedLyrics?

        let api = api
        let amllClient = amllClient
        let qqMusicClient = qqMusicClient
        var sources = LyricSourceCollection()

        await withTaskGroup(of: FetchEvent?.self) { group in
            group.addTask {
                guard song.id > 0, let payload = try? await api.neteaseLyrics(id: song.id) else {
                    return nil
                }
                return .netease(payload)
            }
            if usesAMLL {
                group.addTask {
                    guard let ttml = try? await amllClient.lyrics(songID: song.id) else {
                        return nil
                    }
                    return .amll(ttml)
                }
            }
            if usesQQMusic {
                group.addTask {
                    guard let payload = try? await qqMusicClient.lyrics(for: song) else {
                        return nil
                    }
                    return .qqMusic(payload)
                }
            }

            // Give faster high-priority sources a short chance to arrive.
            // Never delay a cache hit, an explicit source or a complete set.
            var pending = 1 + (usesAMLL ? 1 : 0) + (usesQQMusic ? 1 : 0)
            var selecting = !prefetching && preference == .automatic && pending > 1
            if selecting {
                group.addTask {
                    try? await Task.sleep(for: .milliseconds(300))
                    return .selectionDeadline
                }
            }
            defer { group.cancelAll() }
            for await event in group {
                guard !Task.isCancelled else { break }
                if case .selectionDeadline = event {
                    selecting = false
                } else {
                    pending -= 1
                    if let event { merge(event, into: &sources, song: song) }
                    if pending == 0 { break }
                }
                guard !prefetching, first == nil,
                      !selecting || sources.amllTTML != nil,
                      let candidate = resolve(sources, preference: preference),
                      !selecting || candidate.quality == .amllTTML,
                      candidate.quality != .fallback else { continue }
                #if DEBUG
                print("[Lyrics] song=\(song.id) first=\(candidate.quality)")
                #endif
                first = candidate
                onUpdate(candidate)
            }
        }

        try Task.checkCancellation()
        guard let best = resolve(sources, preference: preference) ?? first else {
            throw LyricSourceError.noLyrics
        }
        if let cached = cache[cacheKey], cached.quality.rawValue >= best.quality.rawValue {
            return cached
        }
        #if DEBUG
        print("[Lyrics] song=\(song.id) stored=\(best.quality) prefetch=\(prefetching)")
        #endif
        store(best, for: cacheKey)
        return best
    }

    private func resolve(
        _ sources: LyricSourceCollection,
        preference: LyricSourcePreference
    ) -> ResolvedLyrics? {
        // The original NetEase fast path accepted untranslated YRC. Do not
        // downgrade it to line timing when another source finishes.
        let ranked = LyricSourceMerger.resolve(sources, preference: preference)
        if preference == .automatic, sources.netease?.yrc != nil,
           (ranked?.quality.rawValue ?? 0) < LyricQuality.neteaseVerbatim.rawValue,
           let timed = LyricSourceMerger.resolve(sources, preference: .netease),
           timed.quality == .neteaseVerbatim {
            return timed
        }
        return ranked
    }

    private func merge(
        _ event: FetchEvent,
        into sources: inout LyricSourceCollection,
        song: LyricsSongMetadata
    ) {
        switch event {
        case .selectionDeadline:
            return
        case .amll(let ttml):
            // AMLL is keyed by the NetEase song ID, but a few files in its
            // database carry different metadata. Never let a mismatched TTML
            // win automatic priority.
            if let metadata = AMLLLyricMetadata(ttml: ttml),
               !metadata.matches(song: song) {
                return
            }
            sources.amllTTML = ttml
        case .netease(let payload):
            sources.netease = payload
        case .qqMusic(let payload):
            sources.qqMusic = payload
        }
    }

    private func store(_ lyrics: ResolvedLyrics, for key: CacheKey) {
        cache[key] = lyrics
        cacheOrder.removeAll { $0 == key }
        cacheOrder.append(key)
        while cacheOrder.count > 48 {
            cache.removeValue(forKey: cacheOrder.removeFirst())
        }
    }
}

private extension LyricSourcePreference {
    func usesSource(
        _ source: LyricSource,
        enabledInAuto: Bool
    ) -> Bool {
        switch self {
        case .automatic:
            enabledInAuto
        case .amll:
            source == .amll
        case .netease:
            source == .netease
        case .custom:
            false
        case .qqMusic:
            source == .qqMusic
        }
    }
}
