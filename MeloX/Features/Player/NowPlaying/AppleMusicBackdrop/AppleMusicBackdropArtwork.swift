import SwiftUI
import UIKit

private struct AppleMusicBackdropArtworkKey: Hashable {
    let url: URL?
    let blurRadius: Double
    let isLowPower: Bool
}

@MainActor
private final class AppleMusicBackdropArtworkCache {
    static let shared = AppleMusicBackdropArtworkCache()

    private var rawImages: [URL: UIImage] = [:]
    private var rawImageOrder: [URL] = []
    private var rawTasks: [URL: Task<UIImage?, Never>] = [:]
    private var bakedTasks: [AppleMusicBackdropArtworkKey: Task<UIImage?, Never>] = [:]

    func cachedBakedImage(
        for sourceURL: URL,
        blurRadius: Double,
        isLowPower: Bool
    ) -> UIImage? {
        ArtworkBackdropRenderer.cachedImage(
            for: sourceURL,
            blurRadius: blurRadius,
            isLowPower: isLowPower
        )
    }

    func image(
        for sourceURL: URL,
        blurRadius: Double,
        isLowPower: Bool
    ) async -> UIImage? {
        if let cached = cachedBakedImage(
            for: sourceURL,
            blurRadius: blurRadius,
            isLowPower: isLowPower
        ) {
            return cached
        }

        let key = AppleMusicBackdropArtworkKey(
            url: sourceURL,
            blurRadius: blurRadius,
            isLowPower: isLowPower
        )
        if let existing = bakedTasks[key] {
            return await existing.value
        }

        let task = Task<UIImage?, Never> { [weak self] in
            guard let self else { return nil }
            if let raw = await self.rawImage(for: sourceURL) {
                if let baked = await ArtworkBackdropRenderer.shared.bakedImage(
                    from: raw,
                    sourceURL: sourceURL,
                    blurRadius: blurRadius,
                    isLowPower: isLowPower
                ) {
                    return baked
                }
                return raw
            }

            let assets = await ArtworkAccentColorProvider.shared.detailAssets(
                for: sourceURL,
                fallbackPrefersDarkAppearance: true
            )
            if let blurred = assets.blurredBackdropImage {
                return UIImage(cgImage: blurred, scale: 1, orientation: .up)
            }
            return nil
        }
        bakedTasks[key] = task
        let result = await task.value
        bakedTasks[key] = nil
        return result
    }

    private func rawImage(for sourceURL: URL) async -> UIImage? {
        if let cached = rawImages[sourceURL] {
            return cached
        }
        if let existing = rawTasks[sourceURL] {
            return await existing.value
        }

        let task = Task<UIImage?, Never> {
            let optimizedURL = Self.optimizedArtworkURL(for: sourceURL)
            if let image = await Self.download(from: optimizedURL) {
                return image
            }
            if optimizedURL != sourceURL,
               let image = await Self.download(from: sourceURL) {
                return image
            }
            return nil
        }
        rawTasks[sourceURL] = task
        let image = await task.value
        rawTasks[sourceURL] = nil
        if let image {
            rawImages[sourceURL] = image
            rawImageOrder.removeAll { $0 == sourceURL }
            rawImageOrder.append(sourceURL)
            while rawImageOrder.count > 8 {
                let evicted = rawImageOrder.removeFirst()
                rawImages.removeValue(forKey: evicted)
            }
        }
        return image
    }

    private static func download(from url: URL) async -> UIImage? {
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.cachePolicy = .useProtocolCachePolicy
        request.setValue("MeloX/1.0", forHTTPHeaderField: "User-Agent")

        guard let (data, response) = try? await URLSession.shared.data(for: request) else {
            return nil
        }
        if let httpResponse = response as? HTTPURLResponse,
           !(200..<300).contains(httpResponse.statusCode) {
            return nil
        }
        return await Task.detached(priority: .userInitiated) {
            UIImage(data: data)
        }.value
    }

    nonisolated private static func optimizedArtworkURL(for url: URL) -> URL {
        guard var components = URLComponents(
            url: url,
            resolvingAgainstBaseURL: false
        ) else {
            return url
        }
        if components.scheme?.lowercased() == "http" {
            components.scheme = "https"
        }
        guard components.host?.hasSuffix(".music.126.net") == true else {
            return components.url ?? url
        }
        var queryItems = components.queryItems ?? []
        queryItems.removeAll {
            $0.name.caseInsensitiveCompare("param") == .orderedSame
        }
        queryItems.append(URLQueryItem(name: "param", value: "300y300"))
        components.queryItems = queryItems
        return components.url ?? url
    }
}

/// Manages pre-blurred artwork loading and smooth song-switch crossfades
/// outside the backdrop's per-frame `TimelineView`.
struct AppleMusicBackdropArtwork<ArtworkContent: View>: View {
    @Environment(\.accessibilityReduceMotion)
    private var accessibilityReduceMotion

    let artworkURL: URL?
    let blurRadius: Double
    let isLowPower: Bool
    private let artworkContent: (UIImage) -> ArtworkContent

    @State private var displayedURL: URL?
    @State private var displayedBlurRadius: Double = 0
    @State private var displayedIsLowPower = false
    @State private var displayedImage: UIImage?
    @State private var outgoingImage: UIImage?
    @State private var hasOutgoingSource = false
    @State private var incomingOpacity = 1.0
    @State private var transitionGeneration: UInt = 0

    init(
        artworkURL: URL?,
        blurRadius: Double,
        isLowPower: Bool,
        @ViewBuilder artworkContent: @escaping (UIImage) -> ArtworkContent
    ) {
        self.artworkURL = artworkURL
        self.blurRadius = blurRadius
        self.isLowPower = isLowPower
        self.artworkContent = artworkContent

        if let artworkURL,
           let cached = AppleMusicBackdropArtworkCache.shared.cachedBakedImage(
               for: artworkURL,
               blurRadius: blurRadius,
               isLowPower: isLowPower
           ) {
            _displayedURL = State(initialValue: artworkURL)
            _displayedBlurRadius = State(initialValue: blurRadius)
            _displayedIsLowPower = State(initialValue: isLowPower)
            _displayedImage = State(initialValue: cached)
        }
    }

    var body: some View {
        ZStack {
            ForEach(artworkLayers) { layer in
                artworkContent(layer.image)
                    .opacity(layer.opacity)
            }
            if artworkLayers.isEmpty {
                Color(red: 0.18, green: 0.18, blue: 0.18)
            }
        }
        .task(id: artworkTaskID) {
            await loadCurrentArtwork()
        }
    }

    private var artworkLayers: [ArtworkLayer] {
        var layers: [ArtworkLayer] = []
        if hasOutgoingSource, let outgoingImage {
            layers.append(ArtworkLayer(image: outgoingImage, opacity: 1))
        }
        if let displayedImage {
            layers.append(
                ArtworkLayer(
                    image: displayedImage,
                    opacity: hasOutgoingSource ? incomingOpacity : 1
                )
            )
        }
        return layers
    }

    private struct ArtworkLayer: Identifiable {
        let image: UIImage
        let opacity: Double

        var id: ObjectIdentifier { ObjectIdentifier(image) }
    }

    private var artworkTaskID: AppleMusicBackdropArtworkKey {
        AppleMusicBackdropArtworkKey(
            url: artworkURL,
            blurRadius: blurRadius,
            isLowPower: isLowPower
        )
    }

    @MainActor
    private func loadCurrentArtwork() async {
        let newURL = artworkURL
        if newURL == displayedURL,
           blurRadius == displayedBlurRadius,
           isLowPower == displayedIsLowPower,
           displayedImage != nil {
            if hasOutgoingSource, incomingOpacity < 1 {
                startCrossfade(for: newURL)
            }
            return
        }

        let isSameArtwork = newURL == displayedURL
        transitionGeneration &+= 1
        let generation = transitionGeneration

        guard let newURL else {
            outgoingImage = nil
            hasOutgoingSource = false
            displayedURL = nil
            displayedImage = nil
            incomingOpacity = 1
            return
        }

        if let cached = AppleMusicBackdropArtworkCache.shared.cachedBakedImage(
            for: newURL,
            blurRadius: blurRadius,
            isLowPower: isLowPower
        ) {
            applyLoadedImage(
                cached,
                url: newURL,
                crossfade: !isSameArtwork && displayedImage != nil
            )
            return
        }

        let previousImage = displayedImage
        if !isSameArtwork {
            outgoingImage = previousImage
            hasOutgoingSource = previousImage != nil
            displayedImage = nil
            incomingOpacity = previousImage != nil ? 0 : 1
        }
        displayedURL = newURL
        displayedBlurRadius = blurRadius
        displayedIsLowPower = isLowPower

        let loaded = await AppleMusicBackdropArtworkCache.shared.image(
            for: newURL,
            blurRadius: blurRadius,
            isLowPower: isLowPower
        )
        guard !Task.isCancelled,
              generation == transitionGeneration,
              displayedURL == newURL else {
            return
        }
        guard let loaded else { return }

        if isSameArtwork {
            var transaction = Transaction(animation: nil)
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                displayedImage = loaded
                outgoingImage = nil
                hasOutgoingSource = false
                incomingOpacity = 1
            }
        } else {
            displayedImage = loaded
            startCrossfade(for: newURL)
        }
    }

    private func applyLoadedImage(
        _ image: UIImage,
        url: URL,
        crossfade: Bool
    ) {
        if crossfade {
            outgoingImage = displayedImage
            hasOutgoingSource = displayedImage != nil
            displayedURL = url
            displayedBlurRadius = blurRadius
            displayedIsLowPower = isLowPower
            displayedImage = image
            incomingOpacity = 0
            startCrossfade(for: url)
        } else {
            var transaction = Transaction(animation: nil)
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                outgoingImage = nil
                hasOutgoingSource = false
                displayedURL = url
                displayedBlurRadius = blurRadius
                displayedIsLowPower = isLowPower
                displayedImage = image
                incomingOpacity = 1
            }
        }
    }

    private func startCrossfade(for readyURL: URL?) {
        guard hasOutgoingSource,
              readyURL == displayedURL,
              incomingOpacity < 1 else {
            return
        }

        let generation = transitionGeneration
        withAnimation(
            accessibilityReduceMotion
                ? nil
                : .timingCurve(0, 0, 0.3, 1, duration: 0.65)
        ) {
            incomingOpacity = 1
        }

        Task { @MainActor in
            if !accessibilityReduceMotion {
                do {
                    try await Task.sleep(for: .seconds(0.65))
                } catch {
                    return
                }
            }
            guard !Task.isCancelled,
                  generation == transitionGeneration,
                  readyURL == displayedURL else {
                return
            }

            var transaction = Transaction(animation: nil)
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                outgoingImage = nil
                hasOutgoingSource = false
            }
        }
    }
}
