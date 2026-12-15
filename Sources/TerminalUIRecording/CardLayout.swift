import TerminalUIRaster

/// A tutorial chapter's card: a screen's picture with its corners rounded,
/// inset on a transparent canvas, and the logo in the top-left corner,
/// over the picture's corner — the frame the cards had when ImageMagick
/// drew them, in pixels at scale 1:
///
/// - the canvas is the picture and ``inset`` all round;
/// - the picture's corners are quarter circles of ``cornerRadius``,
///   anti-aliased by coverage;
/// - the logo is ``logoWidth`` wide, as high as its shape makes it, at
///   ``logoOffset``.
///
/// Every length is multiplied by ``scale``, so an `@2x` card is the same
/// card. Everything is integer arithmetic, so a card is the same bytes on
/// every system.
package struct CardLayout: Sendable {
    package static let inset = 36
    package static let cornerRadius = 18
    package static let logoWidth = 48
    package static let logoOffset = (x: 2, y: 0)

    package let scale: Int

    package init(scale: Int = 1) {
        precondition(scale >= 1, "a scale of at least 1")
        self.scale = scale
    }

    /// `picture` framed as a card, with `logo` drawn in its corner.
    package func card(of picture: PixelCanvas, logo: FlatSVG?) -> PixelCanvas {
        let inset = Self.inset * scale
        var card = PixelCanvas(width: picture.width + 2 * inset, height: picture.height + 2 * inset)
        let one = CoverageRasterizer.one
        let clip = CoverageRasterizer.rasterize(GlyphOutline(contours: [FigureOutline.roundedRectangle(
            left: inset * one, top: inset * one, right: (inset + picture.width) * one,
            bottom: (inset + picture.height) * one, radius: Self.cornerRadius * scale * one)]))
        card.composite(picture, x: inset, y: inset, mask: clip)
        if let logo {
            card.composite(logo.rasterize(width: Self.logoWidth * scale), x: Self.logoOffset.x * scale,
                           y: Self.logoOffset.y * scale)
        }
        return card
    }

    /// A card as a PNG: indexed when it shows at most 256 colours, its
    /// alpha in `tRNS`, which changes none of them; else RGBA.
    package static func png(_ card: PixelCanvas) -> [UInt8] {
        IndexedImage(exactly: card).map(PNGWriter.encode) ?? PNGWriter.encode(card, colourType: .rgba)
    }
}

extension RasterFrameComposer {
    /// One screen as a chapter's card (``CardLayout``), at the composer's
    /// scale, with `logo` in its corner, the screen's colours held as
    /// `colours` says.
    package func card(_ screen: RecordingReader.Screen, frameNumber: Int, logo: FlatSVG?,
                      colours: StillColours = .exact) -> RasterPicture {
        let frame = compose(screen.buffer, windowBackground: screen.windowBackground)
        let card = CardLayout(scale: metrics.scale).card(of: Self.pixels(of: frame.canvas, colours: colours), logo: logo)
        return RasterPicture(bytes: CardLayout.png(card), width: card.width, height: card.height, frames: 1,
                             missing: frame.missing(atFrame: frameNumber), warnings: [])
    }
}
