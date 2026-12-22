import Foundation
import TerminalUIRaster

/// How much of a cell a character's ink covers, counted in the bundled
/// JetBrains Mono: what the stated ink is held to.
enum BundledInk {
    private static let file = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("tools/fonts/JetBrainsMono/JetBrainsMono-Regular.ttf")
    private static let pixelsPerEm = 200
    /// A cell of the documentation's pictures: the font's 0.6 em advance
    /// across, and 1.2 ems — its line height — down.
    private static let cellWidth = 120
    private static let cellHeight = 240
    /// Where the baseline runs: the font's ascent (1.02 em) and descent
    /// (0.3 em) centred in the line.
    private static let baseline = 192

    /// The share covered of each eighth of `character`'s cell, two across
    /// and four down.
    static func parts(of characters: [Character]) throws -> [[Float]] {
        let font = try TrueTypeFont(bytes: [UInt8](Data(contentsOf: file)))
        let source = BuiltinGlyphSource(fonts: FontSet(regular: font), size: GlyphSize(pixelsPerEm: pixelsPerEm))
        let partWidth = cellWidth / 2, partHeight = cellHeight / 4
        return characters.map { character in
            var sums = [Int](repeating: 0, count: 8)
            guard let glyph = source.glyph(character, style: .regular), case .coverage(let coverage) = glyph.pixels else {
                return sums.map { _ in 0 }
            }
            for row in 0..<glyph.height {
                for column in 0..<glyph.width {
                    let x = glyph.left + column, y = baseline + glyph.top + row
                    guard (0..<cellWidth).contains(x), (0..<cellHeight).contains(y) else { continue }
                    sums[y / partHeight * 2 + x / partWidth] += Int(coverage[row * glyph.width + column])
                }
            }
            return sums.map { Float($0) / Float(Int(UInt8.max) * partWidth * partHeight) }
        }
    }
}
