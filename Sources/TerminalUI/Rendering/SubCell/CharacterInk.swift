/// How much of its cell a character's ink covers, and where: what decides
/// how bright a cell of it looks, and which character stands for which shade
/// or shape.
///
/// Counted in JetBrains Mono, the font the documentation's pictures are
/// drawn in, in a cell twice as tall as it is wide. Other terminal fonts
/// differ in weight more than in order: `.` is lightest and `@` heaviest in
/// all of them, and a font's weight moves every character together.
package enum CharacterInk {
    /// `character`'s share of the cell, 0 to 1, or nil where it is not known.
    package static func share(of character: Character) -> Float? {
        guard let scalar = character.unicodeScalars.first, character.unicodeScalars.count == 1 else { return nil }
        if let shade = blocks[scalar] { return shade }
        let index = Int(scalar.value) - firstPrintable
        return glyphs.indices.contains(index) ? glyphs[index].share : nil
    }

    /// The share of the fullest character, `@`: what a picture in characters
    /// has for its brightest.
    package static let fullest: Float = glyphs.map(\.share).max() ?? 1

    /// The printable character whose ink lies nearest `ink`, the share
    /// wanted of each of the cell's eight parts, two across and four down
    /// (``CellSamples``' order).
    ///
    /// Nearest is by the squared differences, part by part, and by the
    /// difference in all, which counts ten times as much as the parts
    /// together: matched on its parts alone a picture comes out too dark,
    /// since a character with ink in the wrong place is worse than one with
    /// none. On photographs and drawings this came nearer the picture,
    /// blurred as an eye blurs it, than the six staggered circles usual for
    /// it (Harri, "ASCII characters are not pixels", 2026), which also need
    /// the picture sampled apart for them.
    package static func nearest(to ink: SIMD8<Float>) -> (character: Character, share: Float) {
        let wanted = ink.sum() / Float(partCount)
        var best = 0
        var least = Float.infinity
        for index in glyphs.indices {
            let glyph = glyphs[index]
            let off = glyph.parts - ink
            let offInAll = glyph.share - wanted
            let distance = (off * off).sum() + wholeWeight * offInAll * offInAll
            if distance < least {
                least = distance
                best = index
            }
        }
        return (glyphs[best].character, glyphs[best].share)
    }

    /// Ten times the parts together: see ``nearest(to:)``.
    private static let wholeWeight = 10 * Float(partCount)

    private struct Glyph {
        let character: Character
        /// Each part's share covered.
        let parts: SIMD8<Float>
        let share: Float
    }

    /// The block elements' shades, a quarter apart (Unicode, U+2580 block).
    private static let blocks: [Unicode.Scalar: Float] = [
        "\u{2591}": 0.25, "\u{2592}": 0.5, "\u{2593}": 0.75, "\u{2588}": 1,
    ]

    private static let firstPrintable = 0x20

    private static let glyphs: [Glyph] = stride(from: 0, to: coverage.count, by: partCount).map { start in
        var parts = SIMD8<Float>.zero
        // Added up in whole numbers: characters with the same ink in
        // different places then have exactly the same share.
        var total = 0
        for part in 0..<partCount {
            let thousandths = Int(coverage[start + part])
            parts[part] = Float(thousandths) / 1000
            total += thousandths
        }
        return Glyph(character: Character(Unicode.Scalar(UInt8(firstPrintable + start / partCount))), parts: parts,
                     share: Float(total) / Float(1000 * partCount))
    }

    private static let partCount = SIMD8<Float>.scalarCount

    /// The printable ASCII characters, space through tilde: how much of each
    /// eighth of the cell is covered, in thousandths, two across and four
    /// down.
    /// `InkTests` counts them again from the font.
    private static let coverage: [UInt16] = [
        0, 0, 0, 0, 0, 0, 0, 0,  // space
        41, 41, 160, 160, 106, 107, 46, 46,  // !
        78, 78, 237, 237, 0, 0, 0, 0,  // "
        54, 54, 349, 374, 374, 349, 47, 47,  // #
        145, 170, 436, 282, 251, 483, 136, 152,  // $
        154, 58, 486, 233, 237, 507, 49, 130,  // %
        114, 83, 386, 132, 390, 556, 144, 84,  // &
        39, 39, 118, 119, 0, 0, 0, 0,  // '
        35, 201, 297, 14, 297, 14, 35, 201,  // (
        201, 35, 14, 297, 14, 297, 201, 35,  // )
        0, 0, 298, 297, 244, 244, 0, 0,  // *
        0, 0, 121, 121, 278, 278, 0, 0,  // +
        0, 0, 0, 0, 41, 60, 172, 69,  // ,
        0, 0, 18, 18, 124, 124, 0, 0,  // -
        0, 0, 0, 0, 69, 69, 50, 50,  // .
        0, 179, 33, 283, 283, 33, 179, 0,  // /
        114, 114, 343, 343, 343, 343, 95, 95,  // 0
        72, 61, 199, 260, 88, 300, 140, 160,  // 1
        115, 114, 151, 336, 263, 192, 143, 151,  // 2
        163, 149, 152, 336, 169, 335, 105, 88,  // 3
        0, 79, 260, 140, 337, 391, 0, 60,  // 4
        156, 147, 389, 170, 169, 339, 101, 92,  // 5
        15, 62, 352, 169, 343, 342, 96, 96,  // 6
        170, 191, 147, 343, 102, 223, 63, 2,  // 7
        113, 113, 354, 353, 365, 365, 99, 99,  // 8
        115, 116, 337, 338, 171, 348, 58, 11,  // 9
        0, 0, 112, 112, 60, 60, 52, 52,  // :
        0, 0, 116, 116, 46, 56, 184, 57,  // ;
        0, 0, 156, 205, 225, 213, 0, 0,  // <
        0, 0, 191, 191, 191, 191, 0, 0,  // =
        0, 0, 213, 159, 205, 222, 0, 0,  // >
        132, 64, 56, 359, 214, 53, 81, 11,  // ?
        110, 129, 334, 427, 425, 419, 276, 116,  // @
        54, 54, 280, 283, 382, 381, 61, 60,  // A
        161, 99, 386, 357, 346, 368, 138, 87,  // B
        107, 120, 318, 147, 326, 167, 89, 100,  // C
        162, 84, 313, 328, 326, 335, 139, 67,  // D
        156, 171, 388, 157, 346, 91, 133, 147,  // E
        159, 175, 369, 132, 346, 80, 60, 0,  // F
        111, 116, 322, 200, 339, 411, 92, 97,  // G
        70, 70, 375, 375, 331, 331, 60, 60,  // H
        152, 152, 173, 173, 190, 190, 130, 130,  // I
        0, 70, 0, 300, 182, 324, 121, 74,  // J
        70, 76, 374, 313, 332, 336, 60, 69,  // K
        70, 0, 300, 0, 320, 61, 113, 167,  // L
        110, 109, 503, 492, 308, 306, 58, 58,  // M
        103, 68, 514, 317, 312, 517, 58, 87,  // N
        112, 112, 315, 315, 324, 324, 93, 93,  // O
        162, 117, 342, 386, 379, 95, 60, 0,  // P
        114, 114, 319, 319, 329, 328, 95, 301,  // Q
        161, 107, 352, 387, 362, 344, 59, 66,  // R
        112, 109, 369, 204, 184, 377, 98, 100,  // S
        191, 191, 177, 177, 150, 150, 30, 30,  // T
        70, 70, 300, 300, 324, 325, 94, 95,  // U
        71, 72, 302, 298, 291, 278, 46, 46,  // V
        104, 104, 469, 456, 457, 445, 80, 80,  // W
        80, 76, 300, 286, 301, 315, 66, 68,  // X
        74, 72, 313, 304, 170, 170, 30, 30,  // Y
        163, 159, 57, 304, 333, 68, 143, 143,  // Z
        174, 133, 300, 0, 300, 0, 174, 133,  // [
        179, 0, 283, 33, 33, 283, 0, 179,  // \
        133, 174, 0, 300, 0, 300, 133, 174,  // ]
        44, 46, 262, 258, 18, 18, 0, 0,  // ^
        0, 0, 0, 0, 0, 0, 200, 200,  // _
        110, 26, 5, 11, 0, 0, 0, 0,  // `
        0, 0, 197, 251, 363, 432, 123, 110,  // a
        70, 0, 392, 257, 340, 323, 113, 105,  // b
        0, 0, 246, 248, 327, 147, 90, 102,  // c
        0, 70, 257, 392, 323, 340, 104, 113,  // d
        0, 0, 236, 238, 416, 307, 92, 99,  // e
        28, 176, 425, 259, 283, 17, 57, 3,  // f
        0, 0, 258, 283, 355, 381, 149, 304,  // g
        70, 0, 392, 260, 300, 300, 60, 60,  // h
        59, 98, 204, 153, 114, 279, 143, 170,  // i
        0, 156, 196, 238, 0, 300, 195, 214,  // j
        70, 0, 300, 218, 399, 332, 60, 70,  // k
        210, 8, 292, 33, 257, 103, 14, 162,  // l
        0, 0, 342, 307, 403, 403, 81, 81,  // m
        0, 0, 282, 260, 300, 300, 60, 60,  // n
        0, 0, 246, 246, 325, 325, 90, 90,  // o
        0, 0, 283, 258, 339, 323, 292, 105,  // p
        0, 0, 257, 282, 322, 339, 105, 292,  // q
        0, 0, 264, 277, 300, 45, 60, 0,  // r
        0, 0, 253, 196, 293, 354, 109, 108,  // s
        45, 0, 449, 200, 297, 58, 25, 142,  // t
        0, 0, 190, 190, 324, 324, 92, 91,  // u
        0, 0, 202, 197, 303, 294, 46, 46,  // v
        0, 0, 281, 272, 440, 433, 73, 73,  // w
        0, 0, 215, 215, 301, 302, 70, 70,  // x
        0, 0, 202, 197, 285, 286, 195, 57,  // y
        0, 0, 184, 309, 282, 141, 140, 140,  // z
        23, 229, 149, 217, 152, 220, 23, 229,  // {
        85, 85, 150, 150, 150, 150, 85, 85,  // |
        230, 25, 247, 132, 253, 133, 230, 25,  // }
        0, 0, 180, 98, 121, 203, 0, 0,  // ~
    ]
}
