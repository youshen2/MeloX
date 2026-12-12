import SwiftUI
import ImageIO

/// file:// artwork is decoded off the main actor. URLSession/AsyncImage cannot load these files.
struct LocalMusicArtworkView: View {
    let url: URL?
    var circular = false
    @SwiftUI.State private var image: CGImage?
    @SwiftUI.State private var pixelSize = 128
    @Environment(\.displayScale) private var displayScale
    private var requestKey: String { (url?.path ?? "") + ":" + String(pixelSize) }

    var body: some View {
        ZStack {
            Color.secondary.opacity(0.09)
            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: circular ? "person.fill" : "music.note")
                    .font(.system(size: 34, weight: .light))
                    .foregroundStyle(.secondary.opacity(0.5))
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .clipped()
        .clipShape(.rect(cornerRadius: circular ? 10_000 : 9))
        .background {
            GeometryReader { geometry in
                Color.clear.onAppear { updateSize(geometry.size.width) }
                    .onChange(of: geometry.size.width) { _, width in updateSize(width) }
            }
        }
        .task(id: requestKey) {
            image = nil
            guard let url else { return }
            let decoded = await LocalMusicImageCache.shared.image(for: url, pixels: pixelSize)
            guard !Task.isCancelled else { return }
            image = decoded
        }
    }
    private func updateSize(_ width: CGFloat) {
        let target = Int((width * displayScale).rounded(.up))
        pixelSize = [128, 256, 512, 800].first { $0 >= target } ?? 800
    }

}

/// NSCache is thread-safe. A bounded operation queue keeps image decompression
/// off the main actor without serializing every visible cover behind one actor.
nonisolated final class LocalMusicImageCache: @unchecked Sendable {
    static let shared = LocalMusicImageCache()
    private let cache: NSCache<NSString, CGImage> = {
        let cache = NSCache<NSString, CGImage>()
        cache.totalCostLimit = 40 * 1024 * 1024
        return cache
    }()
    private let decoders: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 4
        queue.qualityOfService = .userInitiated
        return queue
    }()
    func releaseImages() {
        decoders.addBarrierBlock { self.cache.removeAllObjects() }
    }

    func image(for url: URL, pixels: Int) async -> CGImage? {
        let cancelled = DecodeCancellation()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
            decoders.addOperation { [self] in
                guard !cancelled.value else { continuation.resume(returning: nil); return }
                let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
                let size = (attributes?[.size] as? NSNumber)?.int64Value ?? 0
                let modified = (attributes?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
                let key = "\(url.path):\(pixels):\(size):\(modified)" as NSString
                if let cached = cache.object(forKey: key) { continuation.resume(returning: cached); return }
                let image: CGImage? = autoreleasepool {
                    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
                    return CGImageSourceCreateThumbnailAtIndex(source, 0, [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceThumbnailMaxPixelSize: pixels,
                        kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceShouldCacheImmediately: true
                    ] as CFDictionary)
                }
                if let image { cache.setObject(image, forKey: key as NSString, cost: image.bytesPerRow * image.height) }
                continuation.resume(returning: image)
            }
            }
        } onCancel: { cancelled.cancel() }
    }
    private final class DecodeCancellation: @unchecked Sendable {
        private let lock = NSLock()
        private var cancelled = false
        var value: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }
        func cancel() { lock.lock(); cancelled = true; lock.unlock() }
    }
}
