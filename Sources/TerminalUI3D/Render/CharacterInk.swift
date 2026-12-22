/// How much of its cell a character's ink covers: what decides how bright a
/// cell of it looks, and so which character stands for which shade.
///
/// Counted in JetBrains Mono, the font the documentation's pictures are
/// drawn in, in a cell twice as tall as it is wide. Other terminal fonts
/// differ in weight more than in order: `.` is lightest and `@` heaviest in
/// all of them, and a font's weight moves every step together.
enum CharacterInk {
    /// `character`'s share of the cell, 0 to 1, or nil where it is not known.
    static func share(of character: Character) -> Float? {
        guard let scalar = character.unicodeScalars.first, character.unicodeScalars.count == 1 else { return nil }
        if let shade = blocks[scalar] { return shade }
        let index = Int(scalar.value) - firstPrintable
        return perMille.indices.contains(index) ? Float(perMille[index]) / 1000 : nil
    }

    /// The block elements' shades, a quarter apart (Unicode, U+2580 block).
    private static let blocks: [Unicode.Scalar: Float] = [
        "\u{2591}": 0.25, "\u{2592}": 0.5, "\u{2593}": 0.75, "\u{2588}": 1,
    ]

    private static let firstPrintable = 0x20
    /// The printable ASCII characters, space through tilde, in thousandths
    /// of a cell.
    private static let perMille: [Int] = [
        0, 88, 79, 206, 257, 232, 236, 39, 137, 137, 135, 100, 43, 36, 30, 124,
        224, 160, 183, 187, 159, 195, 185, 155, 233, 187, 56, 72, 100, 96, 100, 121,
        280, 195, 243, 172, 219, 199, 165, 211, 209, 161, 134, 204, 129, 243, 247, 211,
        193, 240, 230, 194, 137, 197, 176, 274, 187, 145, 171, 152, 124, 152, 81, 50,
        19, 185, 200, 145, 200, 173, 156, 216, 180, 152, 162, 181, 135, 202, 158, 165,
        200, 200, 118, 164, 152, 151, 136, 196, 147, 153, 149, 155, 118, 159, 75,
    ]
}
