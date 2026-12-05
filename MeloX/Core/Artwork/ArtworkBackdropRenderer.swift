import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import UIKit

/// Prepares and caches a small, edge-clamped, pre-blurred artwork texture off
/// the main thread so the Now Playing backdrop never runs a full-screen
/// per-frame Gaussian blur.
actor ArtworkBackdropRenderer {
    static let shared = ArtworkBackdropRenderer()

    nonisolated static let standardPixelSize = 256
    nonisolated static let lowPowerPixelSize = 160

    private nonisolated static let imageCache = ArtworkBackdropImageCache()
    private let ciContext = CIContext(options: [.cacheIntermediates: false])
    private let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

    func bakedImage(
        from sourceImage: UIImage,
        sourceURL: URL,
        blurRadius: Double,
        isLowPower: Bool = ProcessInfo.processInfo.isLowPowerModeEnabled
    ) -> UIImage? {
        let pixelSize = isLowPower
            ? Self.lowPowerPixelSize
            : Self.standardPixelSize
        let quantizedRadius = min(max((blurRadius / 2).rounded() * 2, 0), 48)
        let cacheKey = Self.cacheKey(
            sourceURL: sourceURL,
            pixelSize: pixelSize,
            blurRadius: quantizedRadius
        )
        if let cached = Self.imageCache.image(forKey: cacheKey) {
            return cached
        }

        guard let cgImage = sourceImage.cgImage else {
            return nil
        }

        var ciImage = CIImage(cgImage: cgImage)
        ciImage = downsampled(ciImage, pixelSize: pixelSize)
        guard let blurred = blurredBackdrop(
            ciImage,
            blurRadius: quantizedRadius
        ) else {
            return nil
        }

        let result = UIImage(cgImage: blurred, scale: 1, orientation: .up)
        Self.imageCache.insert(result, forKey: cacheKey)
        return result
    }

    nonisolated static func cachedImage(
        for sourceURL: URL,
        blurRadius: Double,
        isLowPower: Bool = ProcessInfo.processInfo.isLowPowerModeEnabled
    ) -> UIImage? {
        let pixelSize = isLowPower
            ? Self.lowPowerPixelSize
            : Self.standardPixelSize
        let quantizedRadius = min(max((blurRadius / 2).rounded() * 2, 0), 48)
        return imageCache.image(
            forKey: cacheKey(
                sourceURL: sourceURL,
                pixelSize: pixelSize,
                blurRadius: quantizedRadius
            )
        )
    }

    nonisolated static func clearCache() {
        imageCache.removeAll()
    }

    private func downsampled(
        _ image: CIImage,
        pixelSize: Int
    ) -> CIImage {
        let extent = image.extent
        guard !extent.isInfinite else { return image }

        let maximumDimension = max(extent.width, extent.height)
        guard maximumDimension > CGFloat(pixelSize) else {
            return image
        }

        let scale = CGFloat(pixelSize) / maximumDimension
        let filter = CIFilter.lanczosScaleTransform()
        filter.inputImage = image
        filter.scale = Float(scale)
        filter.aspectRatio = 1
        return filter.outputImage ?? image
    }

    private func blurredBackdrop(
        _ image: CIImage,
        blurRadius: Double
    ) -> CGImage? {
        let extent = image.extent.integral
        guard !extent.isEmpty, !extent.isInfinite else {
            return nil
        }

        let outputImage: CIImage
        if blurRadius > 0.5 {
            let filter = CIFilter.gaussianBlur()
            filter.inputImage = image.clampedToExtent()
            filter.radius = Float(blurRadius)
            guard let cropped = filter.outputImage?.cropped(to: extent) else {
                return nil
            }
            outputImage = cropped
        } else {
            outputImage = image
        }

        return ciContext.createCGImage(
            outputImage,
            from: extent,
            format: .RGBA8,
            colorSpace: colorSpace
        )
    }

    nonisolated private static func cacheKey(
        sourceURL: URL,
        pixelSize: Int,
        blurRadius: Double
    ) -> String {
        "\(sourceURL.absoluteString)#p\(pixelSize)#b\(Int(blurRadius.rounded()))"
    }
}

nonisolated private final class ArtworkBackdropImageCache:
    NSObject, @unchecked Sendable {
    private let storage = NSCache<NSString, UIImage>()

    override init() {
        super.init()
        storage.countLimit = 16
        storage.totalCostLimit = 8 * 1_024 * 1_024
    }

    func image(forKey key: String) -> UIImage? {
        storage.object(forKey: key as NSString)
    }

    func insert(_ image: UIImage, forKey key: String) {
        let pixelCost = Int(
            image.size.width * image.size.height * image.scale * image.scale * 4
        )
        storage.setObject(image, forKey: key as NSString, cost: pixelCost)
    }

    func removeAll() {
        storage.removeAllObjects()
    }
}
