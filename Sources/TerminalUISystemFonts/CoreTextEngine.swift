#if canImport(CoreText)
import CoreGraphics
import CoreText
import Foundation
import TerminalUIRaster

/// CoreText's glyphs: the user's fixed-pitch font, font files, or the
/// system cascade, drawn at one size with grayscale anti-aliasing.
///
/// A cluster is laid out as a `CTLine` in one font and drawn only if every
/// run of the line stayed in that font — CoreText substitutes a fallback
/// for what a font lacks, and that substitution is the cascade's to make,
/// after every font the picture names. An outline is filled as a path, so
/// a synthesized style is the builtin engine's: sheared by its slant, and
/// stroked to grow each side of a stem by its emboldening. A colour font
/// (Apple Color Emoji) is drawn as itself, in premultiplied RGBA.
final class CoreTextEngine: SystemFontEngine {
    /// What CoreText answers for a character no installed font has: a font
    /// of placeholder boxes, which is a missing glyph, not a drawn one.
    private static let lastResortNames: Set = ["LastResort", ".LastResort"]

    let name: String
    let cellAdvance: (units: Int, unitsPerEm: Int)?
    private let pixelsPerEm: CGFloat
    private let faces: Faces?

    /// A family's faces at the source's size. Nil for the cascade, which
    /// asks for a face per cluster.
    private struct Faces {
        var regular: CTFont
        var bold: CTFont?
        var italic: CTFont?
        var boldItalic: CTFont?
    }

    init(_ font: SystemGlyphSource.Font, size: GlyphSize) throws(SystemFontError) {
        pixelsPerEm = CGFloat(size.pixelsPerEm * size.scale)
        switch font {
        case .cascade:
            faces = nil
            name = "the system font cascade"
            cellAdvance = nil
            return
        case .system:
            guard let regular = CTFontCreateUIFontForLanguage(.userFixedPitch, pixelsPerEm, nil) else {
                throw SystemFontError("macOS named no fixed-pitch font: render with --font bundled or --font PATH")
            }
            faces = Faces(regular: regular, bold: Self.styled(regular, .traitBold),
                          italic: Self.styled(regular, .traitItalic),
                          boldItalic: Self.styled(regular, [.traitBold, .traitItalic]))
        case .files(let files):
            let size = pixelsPerEm
            func open(_ path: String?) throws(SystemFontError) -> CTFont? {
                guard let path else { return nil }
                return try Self.font(at: path, size: size)
            }
            faces = Faces(regular: try Self.font(at: files.regular, size: size), bold: try open(files.bold),
                          italic: try open(files.italic), boldItalic: try open(files.boldItalic))
        }
        let regular = faces?.regular
        name = regular.map { CTFontCopyFamilyName($0) as String } ?? ""
        cellAdvance = regular.flatMap(Self.zeroAdvance)
    }

    func glyph(_ character: Character, style: FontStyle) -> GlyphBitmap? {
        let text = String(character)
        let candidates: [(face: CTFont, synthesis: Synthesis)]
        if let faces {
            candidates = style.faces(regular: faces.regular, bold: faces.bold, italic: faces.italic,
                                     boldItalic: faces.boldItalic)
        } else {
            guard let fallback = cascadeFont(for: text) else { return nil }
            candidates = style.faces(regular: fallback, bold: Self.styled(fallback, .traitBold),
                                     italic: Self.styled(fallback, .traitItalic),
                                     boldItalic: Self.styled(fallback, [.traitBold, .traitItalic]))
        }
        for (face, synthesis) in candidates {
            if let glyph = draw(text, in: face, synthesis: synthesis) { return glyph }
        }
        return nil
    }

    // MARK: - Fonts

    private static func font(at path: String, size: CGFloat) throws(SystemFontError) -> CTFont {
        let url = URL(fileURLWithPath: path)
        guard FileManager.default.isReadableFile(atPath: path) else {
            throw SystemFontError("cannot read the font \(path)")
        }
        // A collection's first face, as the builtin engine reads face 0.
        guard let descriptors = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor],
              let first = descriptors.first else {
            throw SystemFontError("\(path): CoreText reads no font in it")
        }
        return CTFontCreateWithFontDescriptor(first, size, nil)
    }

    /// The face of `font`'s family with `traits`, if the family has one: a
    /// copy CoreText makes without the traits is no such face.
    private static func styled(_ font: CTFont, _ traits: CTFontSymbolicTraits) -> CTFont? {
        guard let copy = CTFontCreateCopyWithSymbolicTraits(font, 0, nil, traits, traits),
              CTFontGetSymbolicTraits(copy).isSuperset(of: traits) else { return nil }
        return copy
    }

    /// The digit zero's advance in the font's units.
    private static func zeroAdvance(_ font: CTFont) -> (units: Int, unitsPerEm: Int)? {
        let unitsPerEm = Int(CTFontGetUnitsPerEm(font))
        var character: UniChar = 0x30
        var glyph: CGGlyph = 0
        guard unitsPerEm > 0, CTFontGetGlyphsForCharacters(font, &character, &glyph, 1) else { return nil }
        let unscaled = CTFontCreateCopyWithAttributes(font, CGFloat(unitsPerEm), nil, nil)
        let advance = CTFontGetAdvancesForGlyphs(unscaled, .horizontal, &glyph, nil, 1)
        return advance > 0 ? (Int(advance.rounded()), unitsPerEm) : nil
    }

    /// The font the system would draw `text` in, beside the user's
    /// fixed-pitch font; nil when only the last-resort font has it.
    private func cascadeFont(for text: String) -> CTFont? {
        guard let base = CTFontCreateUIFontForLanguage(.userFixedPitch, pixelsPerEm, nil) else { return nil }
        let font = CTFontCreateForString(base, text as CFString, CFRange(location: 0, length: text.utf16.count))
        return Self.lastResortNames.contains(CTFontCopyPostScriptName(font) as String) ? nil : font
    }

    // MARK: - Drawing

    /// `text` laid out in `font` alone and drawn; nil if any of it would
    /// come from another font.
    private func draw(_ text: String, in font: CTFont, synthesis: Synthesis) -> GlyphBitmap? {
        let attributes = [kCTFontAttributeName: font] as CFDictionary
        guard let attributed = CFAttributedStringCreate(nil, text as CFString, attributes) else { return nil }
        let line = CTLineCreateWithAttributedString(attributed)
        guard let runs = CTLineGetGlyphRuns(line) as? [CTRun] else { return nil }
        let fontName = CTFontCopyPostScriptName(font) as String
        var placed: [(glyph: CGGlyph, position: CGPoint)] = []
        for run in runs {
            let runAttributes = CTRunGetAttributes(run) as NSDictionary
            guard let value = runAttributes[kCTFontAttributeName] else { return nil }
            let runFont = value as! CTFont
            guard CTFontCopyPostScriptName(runFont) as String == fontName else { return nil }
            let count = CTRunGetGlyphCount(run)
            var glyphs = [CGGlyph](repeating: 0, count: count)
            var positions = [CGPoint](repeating: .zero, count: count)
            CTRunGetGlyphs(run, CFRange(location: 0, length: count), &glyphs)
            CTRunGetPositions(run, CFRange(location: 0, length: count), &positions)
            for index in 0..<count {
                guard glyphs[index] != 0 else { return nil }
                placed.append((glyphs[index], positions[index]))
            }
        }
        guard !placed.isEmpty || text.allSatisfy(\.isWhitespace) else { return nil }
        let advance = Int(CTLineGetTypographicBounds(line, nil, nil, nil).rounded())
        if CTFontGetSymbolicTraits(font).contains(.traitColorGlyphs) {
            return drawColour(placed, font: font, line: line, advance: advance)
        }
        return drawOutlines(placed, font: font, synthesis: synthesis, advance: advance)
    }

    private func drawOutlines(_ placed: [(glyph: CGGlyph, position: CGPoint)], font: CTFont, synthesis: Synthesis,
                              advance: Int) -> GlyphBitmap? {
        let path = CGMutablePath()
        for (glyph, position) in placed {
            var place = CGAffineTransform(translationX: position.x, y: position.y)
            if let outline = CTFontCreatePathForGlyph(font, glyph, &place) { path.addPath(outline) }
        }
        var outline: CGPath = path
        if synthesis.contains(.italic) {
            let slant = CGFloat(SyntheticStyle.slantNumerator) / CGFloat(SyntheticStyle.slantDenominator)
            var shear = CGAffineTransform(a: 1, b: 0, c: slant, d: 1, tx: 0, ty: 0)
            outline = path.copy(using: &shear) ?? path
        }
        // A stroke straddles the outline, so a line as wide as two of the
        // builtin engine's per-side offsets grows each side by one.
        let stroke = synthesis.contains(.bold) ? 2 * pixelsPerEm / CGFloat(SyntheticStyle.emboldenDivisor) : 0
        guard !outline.isEmpty else { return empty(advance: advance) }
        let box = Self.pixelBox(outline.boundingBoxOfPath, margin: stroke / 2 + 1)
        guard let context = CGContext(data: nil, width: box.width, height: box.height, bitsPerComponent: 8,
                                      bytesPerRow: box.width, space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        context.setAllowsAntialiasing(true)
        context.setShouldAntialias(true)
        context.translateBy(x: CGFloat(-box.minX), y: CGFloat(-box.minY))
        context.setFillColor(gray: 1, alpha: 1)
        context.addPath(outline)
        context.fillPath()
        if stroke > 0 {
            context.setStrokeColor(gray: 1, alpha: 1)
            context.setLineWidth(stroke)
            context.setLineJoin(.miter)
            context.addPath(outline)
            context.strokePath()
        }
        return Self.bitmap(of: context, box: box, channels: 1, advance: advance)
    }

    private func drawColour(_ placed: [(glyph: CGGlyph, position: CGPoint)], font: CTFont, line: CTLine,
                            advance: Int) -> GlyphBitmap? {
        var glyphs = placed.map(\.glyph)
        var rectangles = [CGRect](repeating: .zero, count: glyphs.count)
        CTFontGetBoundingRectsForGlyphs(font, .horizontal, &glyphs, &rectangles, glyphs.count)
        var bounds = CTLineGetBoundsWithOptions(line, [])
        for (index, rectangle) in rectangles.enumerated() {
            bounds = bounds.union(rectangle.offsetBy(dx: placed[index].position.x, dy: placed[index].position.y))
        }
        guard !bounds.isEmpty, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return empty(advance: advance) }
        let box = Self.pixelBox(bounds, margin: 1)
        guard let context = CGContext(data: nil, width: box.width, height: box.height, bitsPerComponent: 8,
                                      bytesPerRow: box.width * PixelCanvas.bytesPerPixel, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.translateBy(x: CGFloat(-box.minX), y: CGFloat(-box.minY))
        var positions = placed.map(\.position)
        CTFontDrawGlyphs(font, &glyphs, &positions, glyphs.count, context)
        return Self.bitmap(of: context, box: box, channels: PixelCanvas.bytesPerPixel, advance: advance)
    }

    private func empty(advance: Int) -> GlyphBitmap {
        GlyphBitmap(width: 0, height: 0, left: 0, top: 0, advance: advance, pixels: .coverage([]))
    }

    /// Whole pixels around `bounds`, y up as CoreGraphics measures, with
    /// room for anti-aliasing and a stroke.
    private static func pixelBox(_ bounds: CGRect, margin: CGFloat)
        -> (minX: Int, minY: Int, width: Int, height: Int) {
        let minX = Int((bounds.minX - margin).rounded(.down)), minY = Int((bounds.minY - margin).rounded(.down))
        let maxX = Int((bounds.maxX + margin).rounded(.up)), maxY = Int((bounds.maxY + margin).rounded(.up))
        return (minX, minY, max(1, maxX - minX), max(1, maxY - minY))
    }

    /// The context's pixels as a glyph on the pen. A bitmap context's first
    /// row in memory is its top, y = minY + height, so the image's top is
    /// that far above the baseline.
    private static func bitmap(of context: CGContext, box: (minX: Int, minY: Int, width: Int, height: Int),
                               channels: Int, advance: Int) -> GlyphBitmap? {
        guard let data = context.data else { return nil }
        let count = box.width * box.height * channels
        let bytes = [UInt8](UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: count))
        let pixels: GlyphPixels = channels == 1 ? .coverage(bytes) : .premultipliedRGBA(bytes)
        return GlyphBitmap(width: box.width, height: box.height, left: box.minX, top: -(box.minY + box.height),
                           advance: advance, pixels: pixels).croppedToInk()
    }
}
#endif
