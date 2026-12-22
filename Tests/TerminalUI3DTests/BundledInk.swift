import Foundation
import TerminalUIRaster

/// How much of a cell a character's ink covers, counted in the bundled
/// JetBrains Mono: what a ramp's stated ink is held to.
enum BundledInk {
    private static let file = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("tools/fonts/JetBrainsMono/JetBrainsMono-Regular.ttf")
    private static let pixelsPerEm = 200
    /// A cell of the documentation's pictures: the font's 0.6 em advance
    /// across, and 1.2 ems — its line height — down.
    private static let cellPixels = 120 * 240

    /// Each character's ink as a share of the cell, 0 to 1.
    static func shares(of characters: [Character]) throws -> [Float] {
        let font = try TrueTypeFont(bytes: [UInt8](Data(contentsOf: file)))
        let source = BuiltinGlyphSource(fonts: FontSet(regular: font), size: GlyphSize(pixelsPerEm: pixelsPerEm))
        return characters.map { character in
            guard case .coverage(let coverage)? = source.glyph(character, style: .regular)?.pixels else { return -1 }
            let total = coverage.reduce(0) { $0 + Int($1) }
            return Float(total) / Float(Int(UInt8.max) * cellPixels)
        }
    }
}
