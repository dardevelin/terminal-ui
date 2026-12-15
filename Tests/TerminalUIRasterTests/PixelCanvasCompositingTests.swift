import Testing
@testable import TerminalUIRaster

// Porter and Duff's "over" on straight alpha, in integers: what a card's
// transparent canvas is built with.

@Suite("Compositing over a canvas")
struct PixelCanvasCompositingTests {
    @Test
    func aColourOverNothingKeepsItsColourAtItsCoverage() {
        var canvas = PixelCanvas(width: 1, height: 1)
        canvas.composite(RGBA(200, 100, 50), coverage: 128, x: 0, y: 0)
        #expect(canvas[0, 0] == RGBA(200, 100, 50, 128))
    }

    @Test
    func aFullyCoveredOpaqueColourReplacesWhatIsBeneath() {
        var canvas = PixelCanvas(width: 1, height: 1, fill: RGBA(1, 2, 3, 77))
        canvas.composite(RGBA(200, 100, 50), coverage: 255, x: 0, y: 0)
        #expect(canvas[0, 0] == RGBA(200, 100, 50))
    }

    @Test
    func anOpaqueColourOverAnOpaqueOneBlendsByCoverage() {
        var canvas = PixelCanvas(width: 1, height: 1, fill: RGBA(0, 0, 0))
        canvas.composite(RGBA(255, 255, 255), coverage: 51, x: 0, y: 0)
        // 255 · 51 / 255, and the result stays opaque.
        #expect(canvas[0, 0] == RGBA(51, 51, 51))
    }

    @Test
    func translucentOverTranslucentWeighsEachByItsAlpha() {
        var canvas = PixelCanvas(width: 1, height: 1, fill: RGBA(0, 0, 255, 128))
        canvas.composite(RGBA(255, 0, 0, 128), coverage: 255, x: 0, y: 0)
        // αo = 128 + 128 · 127/255 ≈ 191.75 → 192; red is 255 · 128 / 191.75
        // of it ≈ 170.2 → 170, blue 255 · 63.75 / 191.75 ≈ 84.8 → 85.
        #expect(canvas[0, 0] == RGBA(170, 0, 85, 192))
    }

    @Test
    func nothingOverNothingStaysNothing() {
        var canvas = PixelCanvas(width: 1, height: 1)
        canvas.composite(RGBA(9, 9, 9), coverage: 0, x: 0, y: 0)
        #expect(canvas[0, 0] == .transparent)
    }

    @Test
    func aCoverageBitmapLandsWhereItsOriginSaysAndIsClippedToTheCanvas() {
        var canvas = PixelCanvas(width: 3, height: 2)
        let bitmap = CoverageBitmap(width: 2, height: 2, left: 2, top: -1, coverage: [10, 20, 255, 40])
        canvas.composite(RGBA(0, 255, 0), coverage: bitmap)
        // Row -1 is off the canvas; of row 0, column 2 is on it, column 3 not.
        #expect(canvas[2, 0] == RGBA(0, 255, 0, 255))
        #expect(canvas[0, 0] == .transparent && canvas[1, 0] == .transparent && canvas[2, 1] == .transparent)
    }

    @Test
    func aCanvasDrawnOverAnotherAtAnOffsetIsMaskedByCoverage() {
        var canvas = PixelCanvas(width: 3, height: 1)
        let source = PixelCanvas(width: 2, height: 1, fill: RGBA(10, 20, 30))
        canvas.composite(source, x: 1, y: 0, mask: CoverageBitmap(width: 2, height: 1, left: 1, top: 0,
                                                                   coverage: [255, 0]))
        #expect(canvas[0, 0] == .transparent)
        #expect(canvas[1, 0] == RGBA(10, 20, 30))
        #expect(canvas[2, 0] == .transparent)
    }
}

extension PixelCanvasCompositingTests {
    @Test
    func aWholeCanvasDrawnOverAnotherIsClippedToIt() {
        var canvas = PixelCanvas(width: 2, height: 2, fill: RGBA(0, 0, 0))
        var source = PixelCanvas(width: 2, height: 2, fill: RGBA(255, 255, 255, 51))
        source[0, 0] = .transparent
        canvas.composite(source, x: 1, y: -1)
        #expect(canvas[1, 0] == RGBA(51, 51, 51))
        #expect(canvas[0, 0] == RGBA(0, 0, 0) && canvas[0, 1] == RGBA(0, 0, 0) && canvas[1, 1] == RGBA(0, 0, 0))
    }
}
