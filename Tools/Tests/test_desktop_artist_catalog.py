"""Exercise the macOS artist catalog's paging state against controlled responses."""

from pathlib import Path
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[2]
PAGES = ROOT / "MeloXDesktop/Features/Detail/DesktopArtistCatalogPages.swift"

HARNESS = r"""
import Foundation

struct Row: Identifiable { let id: Int }
enum APIError: Error { case invalidResponse }

@main struct CatalogTests {
    @MainActor static func main() async {
        let pages = DesktopArtistCatalogPages()
        var items: [Row] = []
        let append: ([Row]) -> Void = { items.append(contentsOf: $0) }
        await pages.load(all: true, append: append) { offset, limit in
            precondition(limit == 50)
            if offset == 50 { throw APIError.invalidResponse }
            precondition(offset == 0)
            return ((0..<limit).map(Row.init), true)
        }
        precondition(items.count == 50 && pages.errorMessage != nil)

        // Both an empty intermediate response and an entirely repeated page
        // must remain retryable, without replacing the successful first page.
        for items in [[], [Row(id: 49)]] {
            await pages.load(all: true, append: append) { offset, _ in
                precondition(offset == 50)
                return (items, true)
            }
            precondition(pages.hasMore && pages.errorMessage != nil)
        }

        var pending: CheckedContinuation<Void, Never>?
        let stale = Task {
            await pages.load(all: true, append: append) { _, _ in
                await withCheckedContinuation { pending = $0 }
                return ([Row(id: 1234)], false)
            }
        }
        while pending == nil { await Task.yield() }
        // Simulate clearing search while a non-cooperative request is pending.
        stale.cancel()
        await pages.load(all: true, append: append) { offset, _ in
            switch offset {
            case 50: return ([Row(id: 49), Row(id: 50)], true)
            case 52: return ([Row(id: 51)], false)
            default: fatalError("unexpected retry offset")
            }
        }
        pending?.resume()
        await stale.value
        precondition(items.map(\.id) == Array(0...51))
        precondition(!pages.hasMore && !pages.isLoading && pages.errorMessage == nil)
        await pages.load(all: true, append: append) { _, _ in fatalError("refetched a complete catalog") }
    }
}
"""


class ArtistCatalogTests(unittest.TestCase):
    def test_paging_retry_deduplication_and_cancellation(self):
        with tempfile.TemporaryDirectory() as directory:
            harness = Path(directory) / "Harness.swift"
            executable = Path(directory) / "catalog"
            harness.write_text(HARNESS)
            subprocess.run(["swiftc", str(PAGES), str(harness), "-o", str(executable)], check=True)
            subprocess.run([str(executable)], check=True, timeout=10)
