import Foundation
import Testing
import TerminalUIRaster
@testable import TerminalUIRecording

// The logo is drawn from its SVG by the framework's own rasterizer: the
// subset of SVG it is written in is read, and anything outside it refused
// by name, so a change to the logo cannot draw something else quietly.

private let logo = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("assets/logo.svg")

private func svg(_ body: String, viewBox: String = "0 0 4 4") -> String {
    "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"\(viewBox)\">\(body)</svg>"
}

private func refusal(_ text: String) -> String? {
    do {
        _ = try FlatSVG(parsing: text)
        return nil
    } catch {
        return error.description
    }
}

private let red = RGBA(255, 0, 0)

@Suite("A flat SVG")
struct FlatSVGTests {
    @Test
    func theLogoIsReadWhole() throws {
        let picture = try FlatSVG(parsing: String(contentsOf: logo, encoding: .utf8))
        #expect(picture.width == 400 && picture.height == 576)
        // A rounded ground, eight triangles, nine blocks, two eyes.
        #expect(picture.shapes.count == 20)
        #expect(picture.shapes.first?.fill == RGBA(0x0A, 0x0A, 0x0A))
    }

    @Test
    func aRectangleOnWholePixelsCoversExactlyThem() throws {
        let canvas = try FlatSVG(parsing: svg("<rect x=\"1\" y=\"1\" width=\"2\" height=\"2\" fill=\"#ff0000\"/>"))
            .rasterize(width: 4)
        #expect(canvas.width == 4 && canvas.height == 4)
        for y in 0..<4 {
            for x in 0..<4 {
                let inside = (1...2).contains(x) && (1...2).contains(y)
                #expect(canvas[x, y] == (inside ? red : .transparent), "(\(x), \(y))")
            }
        }
    }

    @Test
    func thePictureScalesToTheWidthAskedAndKeepsItsShape() throws {
        let canvas = try FlatSVG(parsing: svg("<rect x=\"1\" y=\"1\" width=\"2\" height=\"2\" fill=\"#ff0000\"/>",
                                              viewBox: "0 0 4 2"))
            .rasterize(width: 8)
        #expect(canvas.width == 8 && canvas.height == 4)
        #expect(canvas[2, 2] == red && canvas[5, 3] == red && canvas[1, 2] == .transparent && canvas[6, 2] == .transparent)
    }

    @Test
    func aStyleClassColoursItsShapesAndAGroupMovesThem() throws {
        let text = svg("""
            <defs><style>
              .warm { fill: #F2994A; }
            </style></defs>
            <g transform="translate(2,1)"><rect class="warm" x="0" y="0" width="1" height="1"/></g>
            """)
        let canvas = try FlatSVG(parsing: text).rasterize(width: 4)
        #expect(canvas[2, 1] == RGBA(0xF2, 0x99, 0x4A))
        #expect(canvas[0, 0] == .transparent)
    }

    @Test
    func laterShapesPaintOverEarlierOnes() throws {
        let canvas = try FlatSVG(parsing: svg("""
            <rect x="0" y="0" width="4" height="4" fill="#ff0000"/>
            <polygon fill="#0000ff" points="0,0 4,0 4,4 0,4"/>
            """)).rasterize(width: 4)
        #expect(canvas[1, 1] == RGBA(0, 0, 255))
    }

    @Test
    func aCircleIsRoundAndFullAtItsHeart() throws {
        let canvas = try FlatSVG(parsing: svg("<circle cx=\"8\" cy=\"8\" r=\"6\" fill=\"#ff0000\"/>", viewBox: "0 0 16 16"))
            .rasterize(width: 16)
        #expect(canvas[8, 8] == red && canvas[7, 7] == red)
        #expect(canvas[0, 0] == .transparent && canvas[15, 15] == .transparent)
        // Symmetric about its centre, and its area within 1% of π·6².
        var area = 0
        for y in 0..<16 {
            for x in 0..<16 {
                #expect(canvas[x, y].alpha == canvas[15 - x, y].alpha && canvas[x, y].alpha == canvas[x, 15 - y].alpha)
                area += Int(canvas[x, y].alpha)
            }
        }
        #expect(abs(area - 113 * 255) < 255)
    }

    @Test
    func aRoundedRectangleLeavesItsCornersOpen() throws {
        let canvas = try FlatSVG(parsing: svg("<rect width=\"16\" height=\"16\" rx=\"6\" fill=\"#ff0000\"/>",
                                              viewBox: "0 0 16 16"))
            .rasterize(width: 16)
        #expect(canvas[0, 0] == .transparent && canvas[15, 0] == .transparent && canvas[0, 15] == .transparent)
        #expect(canvas[8, 0] == red && canvas[0, 8] == red && canvas[8, 8] == red)
    }

    @Test
    func decimalsAreRead() throws {
        let canvas = try FlatSVG(parsing: svg("<rect x=\"0.5\" y=\"0\" width=\"1.5\" height=\"1\" fill=\"#ff0000\"/>"))
            .rasterize(width: 4)
        #expect(canvas[0, 0] == RGBA(255, 0, 0, 128) && canvas[1, 0] == red && canvas[2, 0] == .transparent)
    }

    @Test(arguments: [
        ("<path d=\"M0 0h4v4z\" fill=\"#ff0000\"/>", "<path>"),
        ("<g transform=\"rotate(45)\"><rect width=\"1\" height=\"1\" fill=\"#ff0000\"/></g>", "rotate(45)"),
        ("<rect width=\"1\" height=\"1\" class=\"nowhere\"/>", "nowhere"),
        ("<rect width=\"1\" height=\"1\" fill=\"#ff0000\" stroke=\"#000000\"/>", "stroke"),
        ("<defs><style>.a { fill: #ff0000; stroke: #000; }</style></defs>", "stroke"),
        ("<rect width=\"1\" height=\"1\" fill=\"red\"/>", "red"),
        ("<rect width=\"1\" height=\"1\"/>", "no fill"),
        ("<rect width=\"one\" height=\"1\" fill=\"#ff0000\"/>", "one"),
        ("<image href=\"fox.png\"/>", "<image>"),
    ])
    func whatTheSubsetDoesNotSayIsRefusedByName(body: String, named: String) {
        let message = refusal(svg(body))
        #expect(message?.contains(named) == true, "\(message ?? "accepted")")
    }

    @Test
    func aPictureWithoutAViewBoxIsRefused() {
        #expect(refusal("<svg width=\"4\" height=\"4\"></svg>")?.contains("viewBox") == true)
    }
}
