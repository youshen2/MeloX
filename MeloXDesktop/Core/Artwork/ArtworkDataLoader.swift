import Foundation
import ImageIO

enum ArtworkDataLoader {
    nonisolated static func data(
        from sourceURL: URL,
        preferredPixelSize: Int
    ) async throws -> Data {
        let url = optimizedURL(
            sourceURL,
            preferredPixelSize: preferredPixelSize
        )
        return try await data(from: url)
    }

    nonisolated static func data(from url: URL) async throws -> Data {
        try await ArtworkRequests.shared.load(url)
    }

    nonisolated fileprivate static func fetch(_ url: URL, session: URLSession) async throws -> Data {
        if url.isFileURL { return try Data(contentsOf: url) }
        let cache = MediaDiskCache.images
        let entry = await cache.entry(for: url.absoluteString, extension: "image")
        if let entry, let data = await cache.read(entry) {
            if validImage(data) { return data }
            await cache.discard(entry)
        }
        var request = URLRequest(
            url: url,
            cachePolicy: .reloadIgnoringLocalCacheData,
            timeoutInterval: 20
        )
        request.setValue(
            "image/jpeg,image/*;q=0.8,*/*;q=0.5",
            forHTTPHeaderField: "Accept"
        )

        let (data, response) =
            try await session.data(for: request)
        guard let response = response as? HTTPURLResponse,
              (200..<300).contains(response.statusCode),
              validImage(data) else {
            throw URLError(.badServerResponse)
        }
        if let entry { await cache.store(data, for: entry) }
        return data
    }

    nonisolated private static func validImage(_ data: Data) -> Bool {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return false }
        return CGImageSourceGetCount(source) > 0 && CGImageSourceGetStatus(source) == .statusComplete
    }

    nonisolated private static func optimizedURL(
        _ url: URL,
        preferredPixelSize: Int
    ) -> URL {
        guard url.host?.hasSuffix(".music.126.net") == true,
              var components = URLComponents(
                url: url,
                resolvingAgainstBaseURL: false
              ) else {
            return url
        }

        var queryItems = components.queryItems ?? []
        queryItems.removeAll {
            $0.name.caseInsensitiveCompare("param")
                == .orderedSame
        }
        queryItems.append(
            URLQueryItem(
                name: "param",
                value:
                    "\(preferredPixelSize)y\(preferredPixelSize)"
            )
        )
        components.queryItems = queryItems
        return components.url ?? url
    }
}

private actor ArtworkRequests {
    static let shared = ArtworkRequests()
    private let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.urlCache = nil
        return URLSession(configuration: config)
    }()
    private var pending: [URL: Task<Data, Error>] = [:]

    func load(_ url: URL) async throws -> Data {
        try Task.checkCancellation()
        if let task = pending[url] { return try await task.value }
        let task = Task { [session] in try await ArtworkDataLoader.fetch(url, session: session) }
        pending[url] = task
        defer { pending[url] = nil }
        return try await task.value
    }
}
