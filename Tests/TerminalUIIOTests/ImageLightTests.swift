import Foundation
import Testing
@testable import TerminalUI
@testable import TerminalUIIO

// Pictures averaged as light, seen through where they are transparent, and
// drawn in characters where there is no colour.

private func image(_ pixels: [[UInt8]], width: Int) throws -> ImageBuffer {
    try ImageBuffer(rgba: pixels.flatMap { $0 }, width: width, height: pixels.count / width)
}

private let black: [UInt8] = [0, 0, 0, 255], white: [UInt8] = [255, 255, 255, 255]
private let clear: [UInt8] = [0, 0, 0, 0], red: [UInt8] = [255, 0, 0, 255]

@Suite("Pictures averaged as light, and seen through")
struct ImageLightTests {

    @Test func blackAndWhiteAverageToTheGreyHalfAsBright() throws {
        let mean = try image([black, white], width: 2).downsample(toWidth: 1, height: 1).pixel(at: 0, 0)
        // Half the light is sRGB 188, not the 127 halfway along its numbers.
        #expect(mean.r == 188 && mean.g == 188 && mean.b == 188 && mean.a == 255)
    }

    @Test func aTransparentPixelLendsNoColourToTheMean() throws {
        let mean = try image([red, clear], width: 2).downsample(toWidth: 1, height: 1).pixel(at: 0, 0)
        #expect(mean.r == 255 && mean.g == 0 && mean.b == 0, "red, not a darker red")
        #expect(mean.a == 128, "at half the cover")
    }

    @Test func stretchingRepeatsPixelsExactly() throws {
        let colours: [[UInt8]] = [[1, 2, 3, 255], [200, 100, 50, 7]]
        let wide = try image(colours, width: 2).downsample(toWidth: 4, height: 1)
        #expect(wide.rgba == (colours[0] + colours[0] + colours[1] + colours[1]))
    }

    private func drawn(_ picture: ImageBuffer, over background: Color?) -> Cell {
        var buffer = CellBuffer(width: 1, height: 1)
        buffer[0, 0] = Cell(character: "x", style: Style(foreground: nil, background: background, bold: false,
                                                         italic: false, underline: false))
        HalfBlockRenderer().render(picture, in: Rect(x: 0, y: 0, width: 1, height: 1), into: &buffer)
        return buffer[0, 0]
    }

    @Test func whatIsBeneathShowsThroughATransparentHalf() throws {
        let top = drawn(try image([red, clear], width: 1), over: .rgb(10, 20, 30))
        #expect(top.character == "\u{2580}" && top.style.foreground == .rgb(255, 0, 0))
        #expect(top.style.background == .rgb(10, 20, 30))
    }

    @Test func overTheTerminalsOwnGroundATransparentHalfIsLeftToIt() throws {
        let top = drawn(try image([red, clear], width: 1), over: nil)
        #expect(top.character == "\u{2580}" && top.style.foreground == .rgb(255, 0, 0) && top.style.background == nil)
        let bottom = drawn(try image([clear, red], width: 1), over: nil)
        #expect(bottom.character == "\u{2584}" && bottom.style.foreground == .rgb(255, 0, 0)
                && bottom.style.background == nil)
    }

    @Test func aCellWhollyTransparentIsNotTouched() throws {
        #expect(drawn(try image([clear, clear], width: 1), over: nil).character == "x")
        #expect(drawn(try image([clear, clear], width: 1), over: .rgb(1, 2, 3)).character == "x")
    }

    @Test func aHalfTransparentPixelIsMixedWithWhatIsBeneathAsLight() throws {
        let half: [UInt8] = [255, 255, 255, 128]
        let cell = drawn(try image([half, half], width: 1), over: .rgb(0, 0, 0))
        #expect(cell.style.background == .rgb(188, 188, 188) || cell.style.foreground == .rgb(188, 188, 188))
    }
}

@Suite("Pictures in characters")
@MainActor
struct ASCIIRendererTests {
    /// A grey ramp from black to white across `width` columns.
    private func gradient(width: Int) throws -> ImageBuffer {
        try image((0..<2).flatMap { _ in
            (0..<width).map { column in
                let grey = UInt8(column * 255 / (width - 1))
                return [grey, grey, grey, 255]
            }
        }, width: width)
    }

    private func row(_ renderer: ASCIIRenderer, _ picture: ImageBuffer, width: Int) -> [Cell] {
        var buffer = CellBuffer(width: width, height: 1)
        renderer.render(picture, in: Rect(x: 0, y: 0, width: width, height: 1), into: &buffer)
        return (0..<width).map { buffer[$0, 0] }
    }

    @Test func statedInkIsTheBundledFonts() throws {
        let ramp = ASCIIRenderer.ramp
        for (step, drawn) in zip(ramp, try BundledInk.shares(of: ramp.map(\.character))) {
            #expect(abs(step.ink - drawn) < 0.002, "\(step.character) \(step.ink), drawn \(drawn)")
        }
        #expect(ramp.map(\.ink) == ramp.map(\.ink).sorted())
    }

    @Test func brighterIsFullerOnADarkGroundAndEmptierOnALightOne() throws {
        let inks = Dictionary(uniqueKeysWithValues: ASCIIRenderer.ramp.map { ($0.character, $0.ink) })
        let onDark = try row(ASCIIRenderer(), gradient(width: 16), width: 16).map { try #require(inks[$0.character]) }
        #expect(onDark == onDark.sorted() && onDark.first == 0 && onDark.last == ASCIIRenderer.ramp.last?.ink)
        let onLight = try row(ASCIIRenderer(ground: .light), gradient(width: 16), width: 16)
            .map { try #require(inks[$0.character]) }
        #expect(onLight == onLight.sorted(by: >) && onLight.last == 0)
    }

    @Test func aMiddleGreyHasInkBetweenBareAndFull() throws {
        // sRGB 128 is 22% of white's light: in proportion, barely a colon.
        let grey: [UInt8] = [128, 128, 128, 255]
        #expect(try row(ASCIIRenderer(), image([grey, grey], width: 1), width: 1)[0].character == "*")
    }

    @Test func itAsksForNoColour() throws {
        for cell in try row(ASCIIRenderer(), gradient(width: 16), width: 16) {
            #expect(cell.style.foreground == nil && cell.style.background == nil)
        }
    }

    @Test func aPipelineDrawsAPictureWhereNoColourIsAsked() throws {
        let noColour = TerminalCapabilities.detect(environment: ["TERM": "xterm-256color", "NO_COLOR": "1"])
        for (strategy, pipeline) in [(ImageRenderStrategy.automatic, ImageRenderingPipeline()),
                                     (.automatic, ImageRenderingPipeline(renderers: [HalfBlockRenderer()])),
                                     (.asciiArt, ImageRenderingPipeline(renderers: [HalfBlockRenderer()]))] {
            var buffer = CellBuffer(width: 8, height: 1)
            pipeline.render(try image([white, white], width: 1), in: Rect(x: 0, y: 0, width: 8, height: 1),
                            into: &buffer, strategy: strategy, capabilities: noColour)
            #expect((0..<8).allSatisfy { buffer[$0, 0].character == "@" })
        }
    }
}
