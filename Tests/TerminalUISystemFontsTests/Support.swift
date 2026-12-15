import Foundation
import Testing
import TerminalUIRaster
@testable import TerminalUISystemFonts

// MARK: - Whether the system engine runs here

/// CI sets `TUI_REQUIRE_FREETYPE=1` on its Linux leg: there an engine that
/// cannot load fails its tests instead of skipping them, so a runner image
/// that lost libfreetype is noticed.
let freeTypeRequired = ProcessInfo.processInfo.environment["TUI_REQUIRE_FREETYPE"] == "1"

/// Whether the system engine can draw the bundled font on this machine, or
/// must: a machine without FreeType skips the tests that need it, unless
/// `TUI_REQUIRE_FREETYPE=1` says it may not.
let systemEngineRuns: Bool = freeTypeRequired
    || (try? SystemGlyphSource(.files(Bundled.files), size: GlyphSize(pixelsPerEm: 15))) != nil

/// Whether the machine has a font of its own the engine finds: a container
/// with FreeType but no font at all has none, and the bundled font still
/// works there.
let systemFontRuns: Bool = freeTypeRequired || (try? SystemGlyphSource(.system, size: GlyphSize(pixelsPerEm: 15))) != nil

// MARK: - The bundled font

/// JetBrains Mono under `tools/fonts/JetBrainsMono/` in the checkout, found
/// from this file's own path.
enum Bundled {
    static let directory = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("tools/fonts/JetBrainsMono")

    static func path(_ style: FontStyle) -> String {
        let name = switch style {
        case .regular: "JetBrainsMono-Regular.ttf"
        case .bold: "JetBrainsMono-Bold.ttf"
        case .italic: "JetBrainsMono-Italic.ttf"
        case .boldItalic: "JetBrainsMono-BoldItalic.ttf"
        }
        return directory.appendingPathComponent(name).path
    }

    static let files = SystemFontFiles(regular: path(.regular), bold: path(.bold), italic: path(.italic),
                                       boldItalic: path(.boldItalic))

    static func font(_ style: FontStyle = .regular) throws -> TrueTypeFont {
        try TrueTypeFont(bytes: [UInt8](Data(contentsOf: URL(fileURLWithPath: path(style)))))
    }

    static func builtin(size: GlyphSize) throws -> BuiltinGlyphSource {
        BuiltinGlyphSource(fonts: FontSet(regular: try font(.regular), bold: try font(.bold),
                                          italic: try font(.italic), boldItalic: try font(.boldItalic)),
                           size: size)
    }
}

// MARK: - Measuring glyphs

/// Printable ASCII, the space aside.
let printableASCII: [Character] = (0x21...0x7E).map { Character(Unicode.Scalar(UInt8($0))) }

/// A glyph's ink: the pixels at least `threshold` covered (or opaque, for
/// a colour glyph), as a box relative to the pen, y down, right and bottom
/// exclusive; nil for a glyph with no ink.
struct InkBox: Equatable, CustomStringConvertible {
    var left: Int
    var top: Int
    var right: Int
    var bottom: Int

    var description: String { "x \(left)..<\(right), y \(top)..<\(bottom)" }
}

func inkBox(_ glyph: GlyphBitmap, threshold: UInt8 = 1) -> InkBox? {
    var box: InkBox?
    for y in 0..<glyph.height {
        for x in 0..<glyph.width where ink(glyph, x, y) >= threshold {
            let (left, top) = (glyph.left + x, glyph.top + y)
            if var known = box {
                known.left = min(known.left, left)
                known.top = min(known.top, top)
                known.right = max(known.right, left + 1)
                known.bottom = max(known.bottom, top + 1)
                box = known
            } else {
                box = InkBox(left: left, top: top, right: left + 1, bottom: top + 1)
            }
        }
    }
    return box
}

/// The coverage at a pixel of the glyph's image, or its alpha for colour.
func ink(_ glyph: GlyphBitmap, _ x: Int, _ y: Int) -> UInt8 {
    switch glyph.pixels {
    case .coverage(let coverage): coverage[y * glyph.width + x]
    case .premultipliedRGBA(let colours): colours[(y * glyph.width + x) * 4 + 3]
    }
}

/// The coverage of the glyph at a point relative to the pen; 0 off its image.
func ink(_ glyph: GlyphBitmap, pen x: Int, _ y: Int) -> Int {
    let (column, row) = (x - glyph.left, y - glyph.top)
    guard column >= 0, column < glyph.width, row >= 0, row < glyph.height else { return 0 }
    return Int(ink(glyph, column, row))
}

/// Σ min over Σ max of two glyphs' coverage, both placed on the pen: the
/// intersection over union of anti-aliased ink, 1 for identical images.
func overlap(_ first: GlyphBitmap, _ second: GlyphBitmap) -> (intersection: Int, union: Int) {
    let left = min(first.left, second.left), top = min(first.top, second.top)
    let right = max(first.left + first.width, second.left + second.width)
    let bottom = max(first.top + first.height, second.top + second.height)
    var (intersection, union) = (0, 0)
    for y in top..<max(top, bottom) {
        for x in left..<max(left, right) {
            let (a, b) = (ink(first, pen: x, y), ink(second, pen: x, y))
            intersection += min(a, b)
            union += max(a, b)
        }
    }
    return (intersection, union)
}

/// The room a recording's row gives text: from its baseline up to the
/// row's top and down to its bottom, as the raster and SVG layouts place
/// it — a row of 1.2 em, the baseline at (1.2 em + 0.7 em) / 2 below its
/// top, rounded once (`SVGLayout`).
func rowRoom(pixelsPerEm: Int) -> (above: Int, below: Int) {
    let height = (2 * 6 * pixelsPerEm + 5) / 10
    let above = (height * 10 + 7 * pixelsPerEm + 10) / 20
    return (above, height - above)
}
