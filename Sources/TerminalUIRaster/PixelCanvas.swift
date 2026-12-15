/// An 8-bit-per-channel colour, alpha straight (not premultiplied), in
/// sRGB: what a PNG stores and a GIF palette holds (less the alpha).
package struct RGBA: Hashable, Sendable {
    package var red: UInt8
    package var green: UInt8
    package var blue: UInt8
    package var alpha: UInt8

    package init(_ red: UInt8, _ green: UInt8, _ blue: UInt8, _ alpha: UInt8 = .max) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    package static let transparent = RGBA(0, 0, 0, 0)
}

/// A mutable RGBA image, rows top to bottom, each pixel four bytes in
/// red-green-blue-alpha order — the layout of a PNG's colour type 6
/// scanline, so encoding reads rows straight out of it.
package struct PixelCanvas: Equatable, Sendable {
    package static let bytesPerPixel = 4

    package let width: Int
    package let height: Int
    package private(set) var bytes: [UInt8]

    package init(width: Int, height: Int, fill: RGBA = .transparent) {
        precondition(width >= 0 && height >= 0, "a canvas is \(width)×\(height)")
        self.width = width
        self.height = height
        bytes = [UInt8](repeating: 0, count: width * height * Self.bytesPerPixel)
        if fill != .transparent {
            let pixel = [fill.red, fill.green, fill.blue, fill.alpha]
            for offset in stride(from: 0, to: bytes.count, by: Self.bytesPerPixel) {
                bytes.replaceSubrange(offset..<(offset + Self.bytesPerPixel), with: pixel)
            }
        }
    }

    /// A canvas of `bytes`, four a pixel, rows top to bottom.
    package init(width: Int, height: Int, bytes: [UInt8]) {
        precondition(width >= 0 && height >= 0 && bytes.count == width * height * Self.bytesPerPixel,
                     "\(bytes.count) bytes for a \(width)×\(height) canvas")
        self.width = width
        self.height = height
        self.bytes = bytes
    }

    package subscript(x: Int, y: Int) -> RGBA {
        get {
            let offset = self.offset(x, y)
            return RGBA(bytes[offset], bytes[offset + 1], bytes[offset + 2], bytes[offset + 3])
        }
        set {
            let offset = self.offset(x, y)
            bytes[offset] = newValue.red
            bytes[offset + 1] = newValue.green
            bytes[offset + 2] = newValue.blue
            bytes[offset + 3] = newValue.alpha
        }
    }

    /// Row `y`'s bytes, `width × 4` of them.
    package func row(_ y: Int) -> ArraySlice<UInt8> {
        precondition(y >= 0 && y < height, "row \(y) of \(height)")
        let start = y * width * Self.bytesPerPixel
        return bytes[start..<(start + width * Self.bytesPerPixel)]
    }

    private func offset(_ x: Int, _ y: Int) -> Int {
        precondition(x >= 0 && x < width && y >= 0 && y < height, "(\(x), \(y)) outside \(width)×\(height)")
        return (y * width + x) * Self.bytesPerPixel
    }

    // MARK: - Compositing

    /// `colour` at `coverage` over the pixel at (`x`, `y`): Porter and
    /// Duff's "over" ("Compositing Digital Images", 1984) on straight
    /// alpha, in integers rounded to nearest, so a picture built of layers
    /// is the same bytes on every system. With αs the colour's alpha times
    /// the coverage and αd the pixel's, αo = αs + αd·(1 − αs) and each
    /// channel is (Cs·αs + Cd·αd·(1 − αs)) / αo.
    package mutating func composite(_ colour: RGBA, coverage: UInt8, x: Int, y: Int) {
        let full = Int(UInt8.max)
        let sourceAlpha = (Int(colour.alpha) * Int(coverage) + full / 2) / full
        guard sourceAlpha > 0 else { return }
        let index = offset(x, y)
        // Both weights in 255ths of 255ths, so the sum is αo · 255².
        let sourceWeight = sourceAlpha * full
        let beneathWeight = Int(bytes[index + 3]) * (full - sourceAlpha)
        let total = sourceWeight + beneathWeight
        func channel(_ source: UInt8, _ beneath: UInt8) -> UInt8 {
            UInt8((Int(source) * sourceWeight + Int(beneath) * beneathWeight + total / 2) / total)
        }
        bytes[index] = channel(colour.red, bytes[index])
        bytes[index + 1] = channel(colour.green, bytes[index + 1])
        bytes[index + 2] = channel(colour.blue, bytes[index + 2])
        bytes[index + 3] = UInt8((total + full / 2) / full)
    }

    /// `colour` over the canvas through `coverage`, whose `left` and `top`
    /// place it on the canvas; what falls outside the canvas is dropped.
    package mutating func composite(_ colour: RGBA, coverage bitmap: CoverageBitmap) {
        let (rows, columns) = overlap(of: bitmap)
        for row in rows {
            for column in columns where bitmap[column, row] > 0 {
                composite(colour, coverage: bitmap[column, row], x: bitmap.left + column, y: bitmap.top + row)
            }
        }
    }

    /// `source`, its top-left corner at (`x`, `y`), over the canvas through
    /// `mask`, which is placed on the canvas as a coverage bitmap is: a
    /// pixel of `source` the mask does not reach is not drawn.
    package mutating func composite(_ source: PixelCanvas, x: Int, y: Int, mask: CoverageBitmap) {
        let (rows, columns) = overlap(of: mask)
        for row in rows {
            for column in columns where mask[column, row] > 0 {
                let (canvasX, canvasY) = (mask.left + column, mask.top + row)
                let (sourceX, sourceY) = (canvasX - x, canvasY - y)
                guard sourceX >= 0, sourceX < source.width, sourceY >= 0, sourceY < source.height else { continue }
                composite(source[sourceX, sourceY], coverage: mask[column, row], x: canvasX, y: canvasY)
            }
        }
    }

    /// `source`, its top-left corner at (`x`, `y`), over the canvas; what
    /// falls outside the canvas is dropped.
    package mutating func composite(_ source: PixelCanvas, x: Int, y: Int) {
        for row in max(0, -y)..<max(max(0, -y), min(source.height, height - y)) {
            for column in max(0, -x)..<max(max(0, -x), min(source.width, width - x)) {
                composite(source[column, row], coverage: .max, x: x + column, y: y + row)
            }
        }
    }

    /// The bitmap's rows and columns that land on the canvas.
    private func overlap(of bitmap: CoverageBitmap) -> (rows: Range<Int>, columns: Range<Int>) {
        func span(origin: Int, length: Int, limit: Int) -> Range<Int> {
            let first = max(0, -origin)
            return first..<max(first, min(length, limit - origin))
        }
        return (span(origin: bitmap.top, length: bitmap.height, limit: height),
                span(origin: bitmap.left, length: bitmap.width, limit: width))
    }
}

/// An image of palette indices, row-major, one byte a pixel: the input to
/// an indexed PNG and to a GIF frame.
package struct IndexedImage: Equatable, Sendable {
    /// PNG's PLTE and a GIF colour table both hold at most 256 entries
    /// (PNG §11.2.3, GIF89a §19).
    package static let maximumPaletteCount = 256

    package let width: Int
    package let height: Int
    package let indices: [UInt8]
    package let palette: [RGBA]

    package init(width: Int, height: Int, indices: [UInt8], palette: [RGBA]) {
        precondition(indices.count == width * height, "\(indices.count) indices for \(width)×\(height)")
        precondition((1...Self.maximumPaletteCount).contains(palette.count), "a palette of \(palette.count)")
        precondition(indices.allSatisfy { Int($0) < palette.count }, "an index past the palette")
        self.width = width
        self.height = height
        self.indices = indices
        self.palette = palette
    }
}
