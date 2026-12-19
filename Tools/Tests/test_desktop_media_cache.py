"""Exercise the desktop disk caches in isolated directories."""
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
HARNESS = r'''
import Foundation

@main struct Checks {
    static func check(_ condition: Bool, _ message: String) {
        precondition(condition, message)
    }
    static func main() async throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let images = MediaDiskCache(.images, root: root)
        let audio = MediaDiskCache(.audio, root: root)
        try await images.setLimit(6)
        try await audio.setLimit(0)
        let a = await images.entry(for: "a", extension: "image")!
        let b = await images.entry(for: "b", extension: "image")!
        let c = await images.entry(for: "c", extension: "image")!
        let song = await audio.entry(for: "a", extension: "mp3")!
        let data = Data([1, 2, 3])
        await images.store(data, for: a)
        await images.store(data, for: b)
        check(await images.read(a) == data, "image hit")
        await images.store(data, for: c)
        check(await images.read(b) == nil, "least recently used entry should be evicted")
        check(await images.read(a) == data, "recent image survives")
        await images.store(Data(count: 7), for: b)
        check(await images.usage() == 6, "oversized entry must not evict useful files")
        let restored = MediaDiskCache(.images, root: root)
        check(await restored.usage() == 6, "restore usage")
        check(await restored.read(a) == data, "restore cached files")
        try await restored.setLimit(3)
        check(await restored.usage() == 3, "lower limit takes effect immediately")
        await audio.store(Data(count: 1024), for: song)
        check(await audio.usage() == 1024, "unlimited audio")
        try await restored.clear()
        await restored.store(data, for: c)
        check(await restored.usage() == 0, "old requests cannot undo a clear")
        check(await audio.usage() == 1024, "image clearing leaves audio intact")
        let active = await audio.track(song)!
        try await audio.clear()
        check(await audio.track(song) == nil, "cleared file cannot be reused")
        check(try Data(contentsOf: active.url).count == 1024, "active playback survives clear")
        let partial = root.appending(path: "pending")
        try data.write(to: partial)
        await audio.finish(partial, size: 3, for: song)
        check(await audio.usage() == 0, "stale audio transfer is discarded")
        check(!FileManager.default.fileExists(atPath: partial.path), "remove staging file")
    }
}
'''


class MediaCacheTests(unittest.TestCase):
    def test_cache_lifecycle(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory)
            source = path / "Checks.swift"
            source.write_text(HARNESS)
            subprocess.run(["swiftc", "-parse-as-library", str(source),
                            str(ROOT / "MeloXDesktop/Core/Storage/MediaDiskCache.swift"),
                            "-o", str(path / "checks")], check=True)
            subprocess.run([str(path / "checks"), directory], check=True)
