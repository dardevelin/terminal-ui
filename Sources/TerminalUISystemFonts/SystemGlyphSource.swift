import TerminalUIRaster

/// The font files a family's styles come from, by path. Only regular is
/// required; a style without its file is drawn from the nearest one there
/// is, bold and italic synthesized as the builtin engine synthesizes them.
package struct SystemFontFiles: Hashable, Sendable {
    package var regular: String
    package var bold: String?
    package var italic: String?
    package var boldItalic: String?

    package init(regular: String, bold: String? = nil, italic: String? = nil, boldItalic: String? = nil) {
        self.regular = regular
        self.bold = bold
        self.italic = italic
        self.boldItalic = boldItalic
    }
}

/// Why the system engine could not draw: a message for the person who
/// asked, naming what to do instead.
package struct SystemFontError: Error, CustomStringConvertible {
    package let description: String

    package init(_ description: String) { self.description = description }
}

/// Glyphs drawn by the system's own font engine: CoreText on macOS; on
/// Linux, FreeType, reached with `dlopen` at run time, with fontconfig (or,
/// without it, a scan of the font directories) to find fonts. It plugs in
/// where ``BuiltinGlyphSource`` does.
///
/// Its pixels are the engine's, so they vary with its version: FreeType's
/// by distribution, CoreText's by macOS release. A picture that must be the
/// same bytes everywhere — the docs' — is drawn by the builtin engine.
///
/// Each glyph is drawn once per style at this source's size and kept. On
/// macOS a grapheme cluster is shaped as one glyph (an emoji with a skin
/// tone, a flag, a letter and its accents). FreeType does no shaping, so
/// on Linux a cluster is drawn as ``UnshapedCluster`` spells it, as the
/// builtin engine draws it: the precomposed letter, else the base with its
/// marks over it; an emoji sequence is its first scalar's glyph.
package final class SystemGlyphSource: GlyphSource {
    /// What the source draws with.
    package enum Font: Hashable, Sendable, CustomStringConvertible {
        /// The system's monospaced font: the user's fixed-pitch font on
        /// macOS, fontconfig's `monospace` on Linux.
        case system
        /// These files.
        case files(SystemFontFiles)
        /// Any installed font that has the character: the system's
        /// fallback cascade, consulted after every font a picture names.
        case cascade

        package var description: String {
            switch self {
            case .system: "system"
            case .files(let files): "files(\(files.regular.split(separator: "/").last ?? ""))"
            case .cascade: "cascade"
            }
        }
    }

    package let size: GlyphSize
    private let engine: any SystemFontEngine
    private var cache: [GlyphKey: GlyphBitmap?] = [:]

    /// Keyed by the cluster's scalars, not the `Character`, which compares
    /// by canonical equivalence: "é" and "e" + U+0301 are one `Character`
    /// and two different things to draw.
    private struct GlyphKey: Hashable {
        let scalars: [UInt32]
        let style: FontStyle
    }

    /// Opens `font` for drawing at `size`; throws when the engine cannot
    /// load, a file is not a font it reads, or the system has no font.
    package init(_ font: Font, size: GlyphSize) throws(SystemFontError) {
        self.size = size
        engine = try Self.engine(for: font, size: size)
    }

    /// The family drawn with, as a message names it: "Menlo", "DejaVu
    /// Sans Mono", or "the system font cascade".
    package var name: String { engine.name }

    /// The cell's width in the font's own units: the advance of its digit
    /// zero, which a monospaced font has at its one advance, over its units
    /// per em. Nil for the cascade, which has no one font.
    package var cellAdvance: (units: Int, unitsPerEm: Int)? { engine.cellAdvance }

    package func glyph(_ character: Character, style: FontStyle) -> GlyphBitmap? {
        let key = GlyphKey(scalars: character.unicodeScalars.map(\.value), style: style)
        if let cached = cache[key] { return cached }
        let drawn = engine.glyph(character, style: style)
        cache[key] = drawn
        return drawn
    }

    private static func engine(for font: Font, size: GlyphSize) throws(SystemFontError) -> any SystemFontEngine {
        #if canImport(CoreText)
        return try CoreTextEngine(font, size: size)
        #elseif canImport(Glibc)
        return try FreeTypeEngine(font, size: size)
        #else
        throw SystemFontError("this system has no font engine swtui can use: render with --font bundled")
        #endif
    }
}

/// One font, or the cascade, at one size, as a platform's engine draws it.
protocol SystemFontEngine {
    var name: String { get }
    var cellAdvance: (units: Int, unitsPerEm: Int)? { get }
    func glyph(_ character: Character, style: FontStyle) -> GlyphBitmap?
}

extension GlyphBitmap {
    /// `mark` drawn over this glyph, both placed on one pen: one image
    /// around both, the coverage of ink over ink combined as the same
    /// colour drawn twice, `a + b·(255 − a) / 255`, as the composer
    /// combines a shape's marks. The advance stays this glyph's. Only
    /// coverage is joined; a colour image is returned as it is.
    func overlaid(by mark: GlyphBitmap) -> GlyphBitmap {
        guard case .coverage(let beneath) = pixels, case .coverage(let above) = mark.pixels else { return self }
        guard mark.width > 0, mark.height > 0 else { return self }
        guard width > 0, height > 0 else {
            return GlyphBitmap(width: mark.width, height: mark.height, left: mark.left, top: mark.top,
                               advance: advance, pixels: mark.pixels)
        }
        let full = Int(UInt8.max)
        let left = min(left, mark.left), top = min(top, mark.top)
        let newWidth = max(self.left + width, mark.left + mark.width) - left
        let newHeight = max(self.top + height, mark.top + mark.height) - top
        var joined = [UInt8](repeating: 0, count: newWidth * newHeight)
        for (image, coverage) in [(self, beneath), (mark, above)] {
            for y in 0..<image.height {
                for x in 0..<image.width {
                    let index = (image.top + y - top) * newWidth + image.left + x - left
                    let (under, over) = (Int(joined[index]), Int(coverage[y * image.width + x]))
                    joined[index] = UInt8(under + (over * (full - under) + full / 2) / full)
                }
            }
        }
        return GlyphBitmap(width: newWidth, height: newHeight, left: left, top: top, advance: advance,
                           pixels: .coverage(joined))
    }

    /// The bitmap cut to the pixels that have ink — coverage, or alpha for
    /// colour — so a glyph drawn into a padded image reports where its ink
    /// is; no ink at all leaves an empty image at the pen.
    func croppedToInk() -> GlyphBitmap {
        let channels: Int
        let bytes: [UInt8]
        let inkChannel: Int
        switch pixels {
        case .coverage(let coverage): (channels, bytes, inkChannel) = (1, coverage, 0)
        case .premultipliedRGBA(let colours): (channels, bytes, inkChannel) = (PixelCanvas.bytesPerPixel, colours, 3)
        }
        var (minX, minY, maxX, maxY) = (width, height, -1, -1)
        for y in 0..<height {
            for x in 0..<width where bytes[(y * width + x) * channels + inkChannel] > 0 {
                minX = min(minX, x)
                maxX = max(maxX, x)
                minY = min(minY, y)
                maxY = max(maxY, y)
            }
        }
        guard maxX >= 0 else {
            return GlyphBitmap(width: 0, height: 0, left: 0, top: 0, advance: advance,
                               pixels: channels == 1 ? .coverage([]) : .premultipliedRGBA([]))
        }
        let (newWidth, newHeight) = (maxX - minX + 1, maxY - minY + 1)
        var cropped: [UInt8] = []
        cropped.reserveCapacity(newWidth * newHeight * channels)
        for y in minY...maxY {
            let start = (y * width + minX) * channels
            cropped.append(contentsOf: bytes[start..<(start + newWidth * channels)])
        }
        return GlyphBitmap(width: newWidth, height: newHeight, left: left + minX, top: top + minY, advance: advance,
                           pixels: channels == 1 ? .coverage(cropped) : .premultipliedRGBA(cropped))
    }
}
