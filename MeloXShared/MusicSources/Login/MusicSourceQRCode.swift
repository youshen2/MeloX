import CoreImage.CIFilterBuiltins
import Foundation
import ImageIO
import Vision

enum MusicSourceQRCode {
    static func render(_ url: URL) throws -> CGImage {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(url.absoluteString.utf8)
        guard let image = filter.outputImage, let qr = CIContext().createCGImage(image, from: image.extent) else {
            throw MusicSourceError("INVALID_RESPONSE")
        }
        return qr
    }

    static func verifiedQQImage(_ encoded: String) throws -> CGImage {
        guard encoded.utf8.count <= 49_152, let data = Data(base64Encoded: encoded),
              let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetType(source) as String? == "public.png",
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = info[kCGImagePropertyPixelWidth] as? Int, (64...512).contains(width),
              info[kCGImagePropertyPixelHeight] as? Int == width,
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw MusicSourceError("INVALID_RESPONSE") }
        // Provider PNGs can be smaller than two pixels per QR module. Preserve hard edges and add a quiet zone.
        let size = width * ((512 + width - 1) / width)
        let extent = size + 64
        guard let context = CGContext(data: nil, width: extent, height: extent, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else {
            throw MusicSourceError("INVALID_RESPONSE")
        }
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: extent, height: extent))
        context.interpolationQuality = .none
        context.draw(image, in: CGRect(x: 32, y: 32, width: size, height: size))
        guard let padded = context.makeImage() else { throw MusicSourceError("INVALID_RESPONSE") }
        let request = VNDetectBarcodesRequest()
        request.symbologies = [.qr]
        try VNImageRequestHandler(cgImage: padded).perform([request])
        guard request.results?.count == 1, let raw = request.results?.first?.payloadStringValue,
              let url = URLComponents(string: raw), url.scheme == "https", url.host == "c6.y.qq.com",
              url.user == nil, url.password == nil, url.fragment == nil, url.port == nil || url.port == 443,
              url.path == "/base/fcgi-bin/u", let items = url.queryItems, items.count == 1,
              items[0].name == "__", items[0].value?.isEmpty == false, let verified = url.url else {
            throw MusicSourceError("INVALID_RESPONSE")
        }
        return try render(verified)
    }
}
