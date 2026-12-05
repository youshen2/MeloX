import CoreGraphics
import Foundation

/// A compact, temporally interpolated 16-bit sRGB GPU texture atlas encoding
/// the inverse of the pinch mesh. SwiftUI uploads the immutable `CGImage` to
/// Metal once and samples slices with hardware bilinear filtering, eliminating
/// per-frame buffer uploads and CPU readbacks.
struct DesktopAppleMusicWarpField: @unchecked Sendable {
    let dimension: Int
    let phaseCount: Int
    let texture: CGImage

    nonisolated static let identity: DesktopAppleMusicWarpField = {
        let pixels: [UInt16] = [
            0, .max, 0, .max,
            .max, .max, 0, .max,
            0, 0, 0, .max,
            .max, 0, 0, .max,
        ]
        let texture = makeTexture(
            pixels: pixels,
            width: 2,
            height: 2
        )
        return DesktopAppleMusicWarpField(
            dimension: 2,
            phaseCount: 1,
            texture: texture
        )
    }()

    nonisolated static func makeTexture(
        pixels: [UInt16],
        width: Int,
        height: Int
    ) -> CGImage {
        let data = pixels.withUnsafeBytes { Data($0) } as CFData
        let provider = CGDataProvider(data: data)!
        // SwiftUI passes `sRGB` 16-bit `CGImage` channels straight through to
        // Metal `texture2d<half>` without applying a linear/gamma curve.
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        let bitmapInfo = CGBitmapInfo(
            rawValue: CGImageAlphaInfo.premultipliedLast.rawValue
                | CGBitmapInfo.byteOrder16Little.rawValue
        )
        return CGImage(
            width: width,
            height: height,
            bitsPerComponent: 16,
            bitsPerPixel: 64,
            bytesPerRow: width * 8,
            space: colorSpace,
            bitmapInfo: bitmapInfo,
            provider: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
        )!
    }
}

actor DesktopAppleMusicWarpFieldCache {
    static let shared = DesktopAppleMusicWarpFieldCache()

    private var fields: [Int: DesktopAppleMusicWarpField] = [:]

    func field(
        for mesh: DesktopAppleMusicPinchMesh
    ) -> DesktopAppleMusicWarpField {
        if let field = fields[mesh.index] { return field }
        let field = Self.makeField(for: mesh)
        if fields.count == 2 { fields.remove(at: fields.startIndex) }
        fields[mesh.index] = field
        return field
    }

    private struct Triangle {
        let origin: SIMD2<Float>
        let inverseX: SIMD2<Float>
        let inverseY: SIMD2<Float>
    }

    nonisolated static func makeField(
        for mesh: DesktopAppleMusicPinchMesh
    ) -> DesktopAppleMusicWarpField {
        // 65×65 spatial grid oversamples the 40×40 source mesh by 1.6× per axis
        // with hardware bilinear filtering, and 33 temporal slices keep
        // smoothstep interpolation accurate to <0.0002 while cutting CPU prep
        // and memory by ~8× compared to 129×129×65.
        let dimension = 65
        let phaseCount = 33
        let gridDimension = 41
        let cellDimension = gridDimension - 1
        let pointCount = gridDimension * gridDimension
        let positions = mesh.positions.withUnsafeBytes {
            Array($0.bindMemory(to: SIMD2<Float>.self))
        }
        let offsets = mesh.lookupOffsets.withUnsafeBytes {
            Array($0.bindMemory(to: UInt32.self))
        }
        let candidates = mesh.lookupTriangles.withUnsafeBytes {
            Array($0.bindMemory(to: UInt16.self))
        }
        var pixels = [UInt16]()
        pixels.reserveCapacity(dimension * dimension * phaseCount * 4)

        for phase in 0..<phaseCount {
            let weight = Float(phase) / Float(phaseCount - 1)
            let points = (0..<pointCount).map { index in
                let clip = positions[index]
                    + (positions[pointCount + index] - positions[index]) * weight
                return SIMD2<Float>(clip.x * 0.5 + 0.5, 0.5 - clip.y * 0.5)
            }
            var triangles = [Triangle]()
            triangles.reserveCapacity(cellDimension * cellDimension * 2)
            for y in 0..<cellDimension {
                for x in 0..<cellDimension {
                    let index = y * gridDimension + x
                    let topLeft = points[index]
                    let topRight = points[index + 1]
                    let bottomLeft = points[index + gridDimension]
                    let bottomRight = points[index + gridDimension + 1]
                    triangles.append(triangle(
                        origin: topLeft,
                        x: bottomRight - bottomLeft,
                        y: bottomLeft - topLeft
                    ))
                    triangles.append(triangle(
                        origin: topLeft,
                        x: topRight - topLeft,
                        y: bottomRight - topRight
                    ))
                }
            }

            for y in 0..<dimension {
                for x in 0..<dimension {
                    let destination = SIMD2<Float>(Float(x), Float(y))
                        / Float(dimension - 1)
                    let binX = min(Int(destination.x * 64), 63)
                    let binY = min(Int(destination.y * 64), 63)
                    let bin = binY * 64 + binX
                    var uv = SIMD2<Float>(destination.x, 1 - destination.y)
                    // Match the mesh's draw order at folded triangles.
                    let candidatesInBin = Int(offsets[bin])..<Int(offsets[bin + 1])
                    for candidate in candidatesInBin.reversed() {
                        let index = Int(candidates[candidate])
                        let triangle = triangles[index]
                        let delta = destination - triangle.origin
                        let local = SIMD2<Float>(
                            triangle.inverseX.x * delta.x + triangle.inverseX.y * delta.y,
                            triangle.inverseY.x * delta.x + triangle.inverseY.y * delta.y
                        )
                        guard local.x >= -0.00002, local.x <= 1.00002,
                              local.y >= -0.00002, local.y <= 1.00002,
                              index.isMultiple(of: 2)
                                ? local.y + 0.00002 >= local.x
                                : local.x + 0.00002 >= local.y else { continue }
                        let cell = index / 2
                        let cellOrigin = SIMD2<Float>(
                            Float(cell % cellDimension),
                            Float(cell / cellDimension)
                        )
                        uv = (cellOrigin + local)
                            / Float(cellDimension)
                        break
                    }
                    pixels.append(UInt16((min(max(uv.x, 0), 1) * 65_535).rounded()))
                    pixels.append(UInt16((min(max(uv.y, 0), 1) * 65_535).rounded()))
                    pixels.append(0)
                    pixels.append(.max)
                }
            }
        }
        let texture = DesktopAppleMusicWarpField.makeTexture(
            pixels: pixels,
            width: dimension,
            height: dimension * phaseCount
        )
        return DesktopAppleMusicWarpField(
            dimension: dimension,
            phaseCount: phaseCount,
            texture: texture
        )
    }

    nonisolated private static func triangle(
        origin: SIMD2<Float>,
        x: SIMD2<Float>,
        y: SIMD2<Float>
    ) -> Triangle {
        let determinant = x.x * y.y - x.y * y.x
        let inverse = abs(determinant) >= 0.0000001 ? 1 / determinant : .infinity
        return Triangle(
            origin: origin,
            inverseX: SIMD2<Float>(y.y, -y.x) * inverse,
            inverseY: SIMD2<Float>(-x.y, x.x) * inverse
        )
    }
}
