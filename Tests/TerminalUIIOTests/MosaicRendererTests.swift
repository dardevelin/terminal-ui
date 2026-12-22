import Testing
@testable import TerminalUI
@testable import TerminalUIIO

/// An image of a cell's eight samples, two across and four down, lit where
/// `mask` has a bit and black, or clear, elsewhere.
private func image(_ mask: Int, clear: Bool = false) throws -> ImageBuffer {
    try ImageBuffer(rgba: (0..<8).flatMap { index -> [UInt8] in
        mask >> index & 1 == 1 ? [255, 255, 255, 255] : [0, 0, 0, clear ? 0 : 255]
    }, width: 2, height: 4)
}

private let cell = Rect(x: 0, y: 0, width: 1, height: 1)

@Suite("Images in finer blocks")
struct MosaicRendererTests {
    @Test func aCellKeepsAnEdgeAQuarterOfItHigh() throws {
        var buffer = CellBuffer(width: 1, height: 1)
        MosaicRenderer(.octants).render(try image(0b0000_0111), in: cell, into: &buffer)
        #expect(buffer[0, 0].character == "\u{1CD02}")
        #expect(buffer[0, 0].style.foreground == .rgb(255, 255, 255))
        #expect(buffer[0, 0].style.background == .rgb(0, 0, 0))
    }

    @Test func whereItIsClearTheKnownGroundShows() throws {
        var buffer = CellBuffer(width: 1, height: 1)
        buffer[0, 0].style.background = .rgb(10, 20, 30)
        MosaicRenderer(.octants).render(try image(0b0000_0111, clear: true), in: cell, into: &buffer)
        #expect(buffer[0, 0].character == "\u{1CD02}")
        #expect(buffer[0, 0].style.background == .rgb(10, 20, 30))
    }

    @Test func overTheTerminalsOwnGroundOnlyTheShapeIsColoured() throws {
        var buffer = CellBuffer(width: 1, height: 1)
        MosaicRenderer(.octants).render(try image(0b0101_0101, clear: true), in: cell, into: &buffer)
        #expect(buffer[0, 0].character == "▌")
        #expect(buffer[0, 0].style.foreground == .rgb(255, 255, 255))
        #expect(buffer[0, 0].style.background == nil)
        let before = CellBuffer(width: 1, height: 1)
        buffer = before
        MosaicRenderer(.octants).render(try image(0, clear: true), in: cell, into: &buffer)
        #expect(buffer[0, 0] == before[0, 0])
    }

    @MainActor @Test func thePipelineUsesTheFinestBlocksTheTerminalHas() throws {
        let ghostty = TerminalCapabilities.detect(
            environment: ["TERM_PROGRAM": "ghostty", "TERM_PROGRAM_VERSION": "1.2.0"])
        let picture = try image(0b0000_0111)
        func drawn(_ capabilities: TerminalCapabilities, _ strategy: ImageRenderStrategy = .automatic) -> Character {
            var buffer = CellBuffer(width: 1, height: 1)
            ImageRenderingPipeline().render(picture, in: cell, into: &buffer, strategy: strategy,
                                            capabilities: capabilities)
            return buffer[0, 0].character
        }
        #expect(drawn(ghostty) == "\u{1CD02}")
        #expect(drawn(ghostty, .halfBlock) == "▀")
        #expect(drawn(TerminalCapabilities.detect(environment: [:])) == "▀")
        #expect(drawn(TerminalCapabilities.detect(environment: ["NO_COLOR": "1", "TERMINALUI_BLOCKS": "octants"]))
                .isASCII)
    }
}
