import Foundation
import Observation

@MainActor
@Observable
final class DesktopArtistCatalogPages {
    private(set) var nextOffset = 0
    private(set) var hasMore = true
    private(set) var isLoading = false
    private(set) var errorMessage: String?

    @ObservationIgnored private var seenIDs: Set<Int> = []
    @ObservationIgnored private var requestID: UUID?

    func load<Item: Identifiable>(
        all: Bool,
        append: ([Item]) -> Void,
        fetch: (Int, Int) async throws -> (items: [Item], hasMore: Bool)
    ) async where Item.ID == Int {
        guard hasMore, !Task.isCancelled else { return }
        let requestID = UUID()
        self.requestID = requestID
        isLoading = true
        errorMessage = nil
        defer {
            if self.requestID == requestID {
                self.requestID = nil
                isLoading = false
            }
        }

        do {
            repeat {
                let page = try await fetch(nextOffset, 50)
                try Task.checkCancellation()
                guard self.requestID == requestID else { return }
                let newItems = page.items.filter { seenIDs.insert($0.id).inserted }
                if page.hasMore, newItems.isEmpty {
                    // The endpoint promised more results without making progress. Keep the offset for a retry.
                    throw APIError.invalidResponse
                }
                append(newItems)
                nextOffset += page.items.count
                hasMore = page.hasMore
            } while all && hasMore
        } catch {
            guard !Task.isCancelled, !(error is CancellationError),
                  self.requestID == requestID else { return }
            errorMessage = error.localizedDescription
        }
    }
}
