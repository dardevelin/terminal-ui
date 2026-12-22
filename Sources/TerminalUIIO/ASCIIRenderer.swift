import TerminalUI

/// Draws an image in characters alone, asking for no colour: what a
/// terminal under `NO_COLOR` (no-color.org) shows, and a log keeps.
///
/// Each cell is a character whose ink covers as much of it as the image is
/// bright there, in the terminal's own text colour. Which way round that
/// goes depends on the ground the text is on, which a program cannot ask a
/// terminal without colour for: over ``Ground/dark``, the default, ink is
/// the light part of the picture, and over ``Ground/light`` the dark part.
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
        let scaled = image.downsample(toWidth: rect.width, height: rect.height)
        let plain = Style(foreground: nil, background: nil, bold: false, italic: false, underline: false)
        for row in 0..<rect.height {
            for column in 0..<rect.width {
                let pixel = scaled.pixel(at: column, row)
                guard pixel.a > 0 else { continue }
                // The fullest character covers little over a quarter of its
                // cell, and with no colour to make up the rest, ink in
                // proportion to light leaves a photograph's middle tones
                // almost bare. The square root, between light and how light
                // looks, spreads them over the ramp.
                let brightness = LinearLight.luminance(red: pixel.r, green: pixel.g, blue: pixel.b).squareRoot()
                let cover = Float(pixel.a) / Float(UInt8.max)
                let ink = (ground == .dark ? brightness : 1 - brightness) * cover
                buffer[rect.x + column, rect.y + row] = Cell(character: Self.character(forInk: ink), style: plain)
            }
        }
    }

    /// A character and the share of its cell its ink covers.
    struct Step: Sendable {
        let character: Character
        let ink: Float
    }

    /// The characters a picture is drawn in, emptiest first, their ink
    /// counted in JetBrains Mono in a cell twice as tall as wide.
    static let ramp: [Step] = [
        Step(character: " ", ink: 0), Step(character: ".", ink: 0.030), Step(character: "-", ink: 0.036),
        Step(character: ":", ink: 0.056), Step(character: "=", ink: 0.096), Step(character: "+", ink: 0.100),
        Step(character: "*", ink: 0.135), Step(character: "#", ink: 0.206), Step(character: "%", ink: 0.232),
        Step(character: "@", ink: 0.280),
    ]

    /// The character whose ink is nearest `share` of the fullest one's.
    private static func character(forInk share: Float) -> Character {
        let wanted = share * ramp[ramp.count - 1].ink
        var nearest = ramp[0]
        for step in ramp where abs(step.ink - wanted) < abs(nearest.ink - wanted) { nearest = step }
        return nearest.character
    }
}
