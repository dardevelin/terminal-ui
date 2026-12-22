import Foundation
import TerminalUI

// RGBA pixel buffer used as the canonical input to all
// renderers (half-block, kitty, sixel, etc.). Holds raw bytes +
// dimensions; provides downsample (box-filter) + pixel access +
// rect-mean color helpers used by per-protocol renderers.

/// RGBA pixel buffer. Always 4 bytes per pixel: red, green, blue,
/// alpha, in sRGB with straight alpha — the colours not multiplied by it —
/// as every ``ImageDecoder`` gives them and every renderer reads them.
public struct ImageBuffer: Sendable, Equatable {
    public let rgba: [UInt8]
    public let width: Int
    public let height: Int

    public init(rgba: [UInt8], width: Int, height: Int) throws(ImageBufferError) {
        guard width > 0, height > 0 else {
            throw .nonPositiveDimensions(width: width, height: height)
        }
        let expected = width * height * 4
        guard rgba.count == expected else {
            throw .dimensionMismatch(expected: expected, actual: rgba.count)
        }
        self.rgba = rgba
        self.width = width
        self.height = height
    }

    /// Sample one pixel as RGBA. Returns `(0, 0, 0, 0)` for out-
    /// of-bounds reads — renderers that care about bounds should
    /// check `width`/`height` first.
    public func pixel(at x: Int, _ y: Int) -> (r: UInt8, g: UInt8, b: UInt8, a: UInt8) {
        guard x >= 0, x < width, y >= 0, y < height else {
            return (0, 0, 0, 0)
        }
        let offset = (y * width + x) * 4
        return (rgba[offset], rgba[offset + 1], rgba[offset + 2], rgba[offset + 3])
    }

    /// The image at `targetWidth` × `targetHeight`, each pixel the mean of
    /// the source pixels it covers, or, where the target is the larger, the
    /// one it falls in.
    ///
    /// Pixels are averaged as light, in linear values rather than sRGB's,
    /// and each by its alpha, so a transparent pixel's colour — black, in
    /// most files — does not darken the edge of what is beside it.
    public func downsample(toWidth targetWidth: Int, height targetHeight: Int) -> ImageBuffer {
        guard targetWidth > 0, targetHeight > 0 else {
            // Caller error; return self unchanged rather than
            // crash. Tests pin positive-dim contract via init.
            return self
        }
        guard targetWidth != width || targetHeight != height else { return self }

        var output = [UInt8](repeating: 0, count: targetWidth * targetHeight * Self.channels)
        let columns = (0..<targetWidth).map { Self.covered($0, of: targetWidth, from: width) }
        let decode = LinearLight.fromByte
        rgba.withUnsafeBufferPointer { source in
            for targetY in 0..<targetHeight {
                let rows = Self.covered(targetY, of: targetHeight, from: height)
                for targetX in 0..<targetWidth {
                    let offset = (targetY * targetWidth + targetX) * Self.channels
                    let covered = columns[targetX]
                    // One pixel stays exactly itself.
                    if rows.count == 1, covered.count == 1 {
                        let from = (rows.lowerBound * width + covered.lowerBound) * Self.channels
                        for channel in 0..<Self.channels { output[offset + channel] = source[from + channel] }
                        continue
                    }
                    var light = SIMD3<Float>.zero
                    var cover: Float = 0
                    for y in rows {
                        var from = (y * width + covered.lowerBound) * Self.channels
                        for _ in covered {
                            let alpha = Float(source[from + 3])
                            light += alpha * SIMD3(decode[Int(source[from])], decode[Int(source[from + 1])],
                                                   decode[Int(source[from + 2])])
                            cover += alpha
                            from += Self.channels
                        }
                    }
                    guard cover > 0 else { continue }
                    light /= cover
                    output[offset] = LinearLight.byte(light.x)
                    output[offset + 1] = LinearLight.byte(light.y)
                    output[offset + 2] = LinearLight.byte(light.z)
                    output[offset + 3] = UInt8((cover / Float(rows.count * covered.count)).rounded())
                }
            }
        }
        return (try? ImageBuffer(rgba: output, width: targetWidth, height: targetHeight)) ?? self
    }

    private static let channels = 4

    /// The source rows or columns that target `index` of `count` covers.
    private static func covered(_ index: Int, of count: Int, from extent: Int) -> Range<Int> {
        let start = index * extent / count
        return start..<max(start + 1, (index + 1) * extent / count)
    }
}

/// Error cases for `ImageBuffer.init`. Typed-throws so consumers
/// know exactly what went wrong without `as` chains.
public enum ImageBufferError: Error, Sendable, Equatable {
    case dimensionMismatch(expected: Int, actual: Int)
    case nonPositiveDimensions(width: Int, height: Int)
}
