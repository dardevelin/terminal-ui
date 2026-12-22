import TerminalUI

/// Draws an image in characters alone, asking for no colour: what a
/// terminal under `NO_COLOR` (no-color.org) shows, and a log keeps.
///
/// Each cell is the character whose ink lies most as the image is bright
/// there: as much of it, and in the same parts of the cell, so an edge is
/// drawn in characters that follow it. The ink is the terminal's own text
/// colour, so which way round bright goes depends on the ground the text is
/// on, which a program cannot ask a terminal without colour for: over
/// ``Ground/dark``, the default, ink is the light part of the picture, and
/// over ``Ground/light`` the dark part.
///
/// An ``ImageRenderingPipeline`` holds one from the start. Give it another
/// to draw on a light ground:
///
/// ```swift
/// let pipeline = ImageRenderingPipeline(renderers: [HalfBlockRenderer(), ASCIIRenderer(ground: .light)])
/// ```
public struct ASCIIRenderer: ImageRenderer, Sendable {
    /// The terminal's background, which the characters' ink stands out from.
    public enum Ground: Sendable, Equatable {
        /// Light text on a dark background.
        case dark
        /// Dark text on a light background.
        case light
    }

    /// The ladder's last rung before a placeholder.
    public let supportedProtocol: GraphicsProtocol = .asciiArt
    /// The background the renderer draws for.
    public let ground: Ground

    /// A renderer for text over `ground`.
    public init(ground: Ground = .dark) {
        self.ground = ground
    }

    /// Draw `image` stretched to `rect`. A cell where the image is wholly
    /// transparent is left as it was.
    public func render(_ image: ImageBuffer, in rect: Rect, into buffer: inout CellBuffer) {
        guard rect.width > 0, rect.height > 0 else { return }
        let scaled = image.downsample(toWidth: rect.width * CellSamples.columns, height: rect.height * CellSamples.rows)
        let plain = Style(foreground: nil, background: nil, bold: false, italic: false, underline: false)
        for row in 0..<rect.height {
            for column in 0..<rect.width {
                var ink = SIMD8<Float>.zero
                var isBare = true
                for index in 0..<CellSamples.count {
                    let pixel = scaled.pixel(at: column * CellSamples.columns + index % CellSamples.columns,
                                             row * CellSamples.rows + index / CellSamples.columns)
                    guard pixel.a > 0 else { continue }
                    isBare = false
                    // The fullest character covers little over a quarter of
                    // its cell, and with no colour to make up the rest, ink
                    // in proportion to light leaves a photograph's middle
                    // tones almost bare. The square root, between light and
                    // how light looks, spreads them over the characters.
                    let brightness = LinearLight.luminance(red: pixel.r, green: pixel.g, blue: pixel.b).squareRoot()
                    ink[index] = (ground == .dark ? brightness : 1 - brightness) * Float(pixel.a) / Float(UInt8.max)
                }
                guard !isBare else { continue }
                let character = CharacterInk.nearest(to: ink * CharacterInk.fullest).character
                buffer[rect.x + column, rect.y + row] = Cell(character: character, style: plain)
            }
        }
    }
}
