import TerminalUI

/// Draws an image in the block characters of a ``BlockMosaic``, each cell
/// the character and two colours nearest its part of the image: with
/// octants, a photograph shows edges a quarter of a cell high.
///
/// An ``ImageRenderingPipeline`` draws with one wherever it would draw half
/// blocks and the terminal has finer. Transparency is as
/// ``HalfBlockRenderer`` treats it, except that a cell partly bare over the
/// terminal's own background shows the shape of what covers it in one
/// colour.
public struct MosaicRenderer: ImageRenderer, Sendable {
    /// The protocol a terminal of 24-bit colour and no graphics gets.
    public let supportedProtocol: GraphicsProtocol = .halfBlock

    /// The block characters it draws with.
    public let mosaic: BlockMosaic

    /// A renderer in the block characters of `mosaic`. The terminal must be
    /// able to draw them: ``TerminalCapabilities/blockMosaic`` says which it
    /// is known to.
    public init(_ mosaic: BlockMosaic) {
        self.mosaic = mosaic
    }

    /// Draw `image` stretched to `rect`. A cell where the image is wholly
    /// transparent is left as it was.
    public func render(_ image: ImageBuffer, in rect: Rect, into buffer: inout CellBuffer) {
        guard rect.width > 0, rect.height > 0 else { return }
        let scaled = image.downsample(toWidth: rect.width * CellSamples.columns, height: rect.height * CellSamples.rows)
        for row in 0..<rect.height {
            for column in 0..<rect.width {
                let x = rect.x + column, y = rect.y + row
                guard let drawn = cell(scaled, column: column, row: row,
                                       beneath: { buffer[x, y].style.background }) else { continue }
                buffer[x, y] = drawn
            }
        }
    }

    private func cell(_ image: ImageBuffer, column: Int, row: Int, beneath: () -> Color?) -> Cell? {
        var samples = CellSamples()
        var opacity = SIMD8<Float>.zero
        for index in 0..<CellSamples.count {
            let pixel = image.pixel(at: column * CellSamples.columns + index % CellSamples.columns,
                                    row * CellSamples.rows + index / CellSamples.columns)
            samples[index] = LinearLight.light(red: pixel.r, green: pixel.g, blue: pixel.b)
            opacity[index] = Float(pixel.a) / Float(UInt8.max)
        }
        guard opacity.max() > 0 else { return nil }
        // A cell the image covers is not read: most images are opaque.
        if opacity.min() < 1 {
            guard let ground = beneath()?.nominalRGB else { return shape(samples, opacity: opacity) }
            let under = LinearLight.light(red: ground.red, green: ground.green, blue: ground.blue)
            for index in 0..<CellSamples.count {
                samples[index] = samples[index] * opacity[index] + under * (1 - opacity[index])
            }
        }
        return cell(mosaic.fit(samples))
    }

    /// A cell over a background no program knows: a sample less than half
    /// opaque is bare, and any other is drawn whole.
    private func shape(_ samples: CellSamples, opacity: SIMD8<Float>) -> Cell? {
        var covered = 0
        var light = SIMD3<Float>.zero
        for index in 0..<CellSamples.count where opacity[index] > 0.5 {
            covered |= 1 << index
            light += samples[index]
        }
        guard covered != 0 else { return nil }
        guard covered != 1 << CellSamples.count - 1 else { return cell(mosaic.fit(samples)) }
        return Cell(character: mosaic.silhouette(covering: covered),
                    style: Style(foreground: LinearLight.colour(light / Float(covered.nonzeroBitCount)),
                                 background: nil, bold: false, italic: false, underline: false))
    }

    private func cell(_ drawn: MosaicCell) -> Cell {
        Cell(character: drawn.character, style: Style(foreground: drawn.foreground, background: drawn.background,
                                                      bold: false, italic: false, underline: false))
    }
}
