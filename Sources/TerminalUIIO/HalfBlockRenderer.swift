import TerminalUI

/// Draws an image two pixels to a cell: the upper as the foreground of `▀`
/// (U+2580 UPPER HALF BLOCK), the lower as its background.
///
/// An image larger than twice its cells is averaged down to them, and a
/// smaller one is stretched. Where it is transparent, the background the
/// cell already has shows through; over the terminal's own background,
/// whose colour no program knows, a pixel less than half opaque is left
/// bare and any other is drawn whole.
public struct HalfBlockRenderer: ImageRenderer, Sendable {
    /// The protocol a terminal of 24-bit colour and no graphics gets.
    public let supportedProtocol: GraphicsProtocol = .halfBlock

    /// A half-block renderer.
    public init() {}

    /// Draw `image` stretched to `rect`. A cell where the image is wholly
    /// transparent is left as it was.
    public func render(_ image: ImageBuffer, in rect: Rect, into buffer: inout CellBuffer) {
        guard rect.width > 0, rect.height > 0 else { return }
        let scaled = image.downsample(toWidth: rect.width, height: rect.height * 2)
        for row in 0..<rect.height {
            for column in 0..<rect.width {
                let upper = scaled.pixel(at: column, row * 2), lower = scaled.pixel(at: column, row * 2 + 1)
                let x = rect.x + column, y = rect.y + row
                // A cell it does not touch is not read either: most images
                // are opaque.
                let beneath = upper.a == UInt8.max && lower.a == UInt8.max ? nil : buffer[x, y].style.background
                let top = Self.colour(upper, over: beneath), bottom = Self.colour(lower, over: beneath)
                switch (top, bottom) {
                case (nil, nil): continue
                case (let top?, _):
                    buffer[x, y] = Self.cell(Self.upperHalf, foreground: top, background: bottom ?? beneath)
                case (nil, let bottom?):
                    buffer[x, y] = Self.cell(Self.lowerHalf, foreground: bottom, background: beneath)
                }
            }
        }
    }

    private static let upperHalf: Character = "\u{2580}"
    private static let lowerHalf: Character = "\u{2584}"

    private static func cell(_ character: Character, foreground: Color, background: Color?) -> Cell {
        Cell(character: character, style: Style(foreground: foreground, background: background,
                                                bold: false, italic: false, underline: false))
    }

    /// `pixel` as it looks over `beneath`, or nil where nothing of it shows.
    private static func colour(_ pixel: (r: UInt8, g: UInt8, b: UInt8, a: UInt8), over beneath: Color?) -> Color? {
        if pixel.a == UInt8.max { return .rgb(pixel.r, pixel.g, pixel.b) }
        guard pixel.a > 0 else { return nil }
        guard let ground = beneath?.nominalRGB else {
            return pixel.a > UInt8.max / 2 ? .rgb(pixel.r, pixel.g, pixel.b) : nil
        }
        let cover = Float(pixel.a) / Float(UInt8.max)
        func mixed(_ over: UInt8, _ under: UInt8) -> UInt8 {
            LinearLight.byte(LinearLight.fromByte[Int(over)] * cover + LinearLight.fromByte[Int(under)] * (1 - cover))
        }
        return .rgb(mixed(pixel.r, ground.red), mixed(pixel.g, ground.green), mixed(pixel.b, ground.blue))
    }
}
