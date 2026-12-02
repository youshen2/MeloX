#if os(iOS)
import AVFoundation
import CoreGraphics
import CoreImage
import CoreMedia
import CoreVideo
import Foundation
import OSLog

@available(iOS 26.0, *)
actor StaticArtworkVideoEncoder {
    private let context = CIContext(options: [.cacheIntermediates: false])
    private let size = CGSize(width: 1_440, height: 1_920)
    private static let logger = Logger(subsystem: "moye.MeloX", category: "AnimatedArtwork")

    func previewData(from data: Data) throws -> Data {
        try Task.checkCancellation()
        guard let image = CIImage(
            data: data,
            options: [.applyOrientationProperty: true]
        ), let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let preview = context.pngRepresentation(
                of: cropped(image),
                format: .RGBA8,
                colorSpace: colorSpace,
                options: [:]
              ) else {
            throw URLError(.cannotDecodeContentData)
        }
        return preview
    }

    func encode(previewData: Data, to url: URL) async throws {
        try Task.checkCancellation()
        guard let image = CIImage(data: previewData) else {
            throw URLError(.cannotDecodeContentData)
        }
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        defer {
            if writer.status != .completed { writer.cancelWriting() }
        }
        let input = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: Int(size.width),
                AVVideoHeightKey: Int(size.height),
                AVVideoCompressionPropertiesKey: [
                    AVVideoAverageBitRateKey: 4_000_000,
                    AVVideoExpectedSourceFrameRateKey: 2,
                    AVVideoMaxKeyFrameIntervalKey: 2,
                ],
            ]
        )
        guard writer.canAdd(input) else { throw URLError(.cannotCreateFile) }
        let receiver = writer.inputPixelBufferReceiver(
            for: input,
            pixelBufferAttributes: nil
        )
        try writer.start()
        writer.startSession(atSourceTime: .zero)
        // 两个相同画面组成一秒循环，避免持续编码或制造无关动效。
        for frame in 0..<2 {
            try Task.checkCancellation()
            let buffer = try pixelBuffer(for: image)
            try await receiver.append(
                buffer,
                with: CMTime(value: Int64(frame), timescale: 2)
            )
        }
        receiver.finish()
        await writer.finishWriting()
        try Task.checkCancellation()
        guard writer.status == .completed else {
            throw writer.error ?? URLError(.cannotWriteToFile)
        }
    }

    func normalizeVideo(from source: URL, to destination: URL) async throws {
        try Task.checkCancellation()
        let asset = AVURLAsset(url: source)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw URLError(.cannotDecodeContentData)
        }
        let duration = try await asset.load(.duration)
        let naturalSize = try await track.load(.naturalSize)
        let preferredTransform = try await track.load(.preferredTransform)
        let frameRate = try await track.load(.nominalFrameRate)
        await AnimatedArtworkDiagnostics.shared.record("Video source: \(naturalSize.width)x\(naturalSize.height), duration=\(duration.seconds), fps=\(frameRate)")
        Self.logger.notice("Dynamic artwork source: \(naturalSize.width, privacy: .public)x\(naturalSize.height, privacy: .public), \(duration.seconds, privacy: .public) seconds, \(frameRate, privacy: .public) fps")
        guard duration.seconds.isFinite,
              duration.seconds > 0,
              naturalSize.width > 0,
              naturalSize.height > 0 else {
            throw URLError(.cannotDecodeContentData)
        }
        let bounds = CGRect(origin: .zero, size: naturalSize)
            .applying(preferredTransform)
        // 已符合系统要求的素材保留原始画质，同时避免转码延迟。
        if abs(bounds.width / bounds.height - 0.75) < 0.001,
           frameRate <= 60 {
            try FileManager.default.copyItem(at: source, to: destination)
            try Task.checkCancellation()
            return
        }
        let scale = max(size.width / bounds.width, size.height / bounds.height)
        let transform = preferredTransform
            .concatenating(CGAffineTransform(
                translationX: -bounds.minX,
                y: -bounds.minY
            ))
            .concatenating(CGAffineTransform(scaleX: scale, y: scale))
            .concatenating(CGAffineTransform(
                translationX: (size.width - bounds.width * scale) / 2,
                y: (size.height - bounds.height * scale) / 2
            ))
        var layer = AVVideoCompositionLayerInstruction.Configuration(assetTrack: track)
        layer.setTransform(transform, at: .zero)
        var instruction = AVVideoCompositionInstruction.Configuration()
        instruction.timeRange = CMTimeRange(start: .zero, duration: duration)
        instruction.layerInstructions = [AVVideoCompositionLayerInstruction(configuration: layer)]
        let composition = AVVideoComposition(configuration: .init(
            frameDuration: CMTime(value: 1, timescale: 30),
            instructions: [AVVideoCompositionInstruction(configuration: instruction)],
            renderSize: size
        ))
        guard let exporter = AVAssetExportSession(
            asset: asset,
            presetName: AVAssetExportPresetHighestQuality
        ) else { throw URLError(.cannotCreateFile) }
        exporter.videoComposition = composition
        try await exporter.export(to: destination, as: .mp4)
        try Task.checkCancellation()
    }

    private func cropped(_ image: CIImage) -> CIImage {
        let bounds = image.extent
        let scale = max(size.width / bounds.width, size.height / bounds.height)
        return image.transformed(by: CGAffineTransform(
            translationX: -bounds.minX,
            y: -bounds.minY
        ))
        .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        .transformed(by: CGAffineTransform(
            translationX: (size.width - bounds.width * scale) / 2,
            y: (size.height - bounds.height * scale) / 2
        ))
        .cropped(to: CGRect(origin: .zero, size: size))
    }

    private func pixelBuffer(for image: CIImage) throws -> CVReadOnlyPixelBuffer {
        var buffer: CVPixelBuffer?
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            Int(size.width),
            Int(size.height),
            kCVPixelFormatType_32BGRA,
            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary,
            &buffer
        )
        guard status == kCVReturnSuccess, let buffer else {
            throw URLError(.cannotCreateFile)
        }
        context.render(image, to: buffer)
        return CVReadOnlyPixelBuffer(unsafeBuffer: buffer)
    }
}
#endif
