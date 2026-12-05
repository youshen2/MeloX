import Foundation

@MainActor
enum MusicSourceCatalog {
    static func tracks(matching query: String, in package: MusicSourcePackage) async throws -> [[String: Any]] {
        let operation = try await MusicSourceOperation(package: package)
        do {
            let page = try await operation.run("catalog.search", parameters: [
                "type": "track", "query": query, "limit": 50, "offset": 0
            ])
            guard let items = page["items"] as? [[String: Any]] else { throw MusicSourceError("INVALID_RESPONSE") }
            return items.map { $0["track"] as? [String: Any] ?? $0 }
        } catch let error as MusicSourceError where error.code == "UNAVAILABLE" {
            guard package.manifest.capabilities.contains("feature.invoke"),
                  package.manifest.features?["discovery"]?.contains("searchSuggestions") == true else { throw error }
            let page = try await operation.run("feature.invoke", parameters: [
                "feature": "discovery", "action": "searchSuggestions", "parameters": ["query": query]
            ])
            guard let suggestions = page["items"] as? [[String: Any]] else { throw MusicSourceError("INVALID_RESPONSE") }
            var tracks: [[String: Any]] = []
            var seen = Set<String>()
            for item in suggestions.prefix(20) {
                try Task.checkCancellation()
                guard item["type"] as? String == "track", let id = item["id"] as? String,
                      let title = item["name"] as? String, seen.insert(id).inserted else { continue }
                // Suggestions already carry playable IDs. A metadata outage should not erase them.
                var track: [String: Any] = ["trackId": id, "title": title]
                if package.manifest.capabilities.contains("catalog.track"),
                   let details = try? await operation.run("catalog.track", parameters: ["trackId": id]),
                   details["trackId"] as? String == id, details["title"] is String {
                    track = details
                }
                tracks.append(track)
            }
            try Task.checkCancellation()
            return tracks
        }
    }
}
