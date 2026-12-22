import Testing
@testable import TerminalUI
import TerminalUI3D

private let scene = Scene3D(models: [Model3D(.torus(), materials: [Material(.rgb(220, 140, 60))])])

@MainActor
private func draw(_ mosaic: BlockMosaic, _ shading: ShadingStyle = .image(), theme: any Theme = DarkTestTheme())
    -> [Character: Int] {
    let buffer = renderedBuffer(SceneView(scene, shading: shading).framing(.fit())
        .environment(\.blockMosaic, mosaic), width: 40, height: 20, theme: theme)
    var counts: [Character: Int] = [:]
    for y in 0..<buffer.height {
        for x in 0..<buffer.width { counts[buffer[x, y].character, default: 0] += 1 }
    }
    return counts
}

private func within(_ range: ClosedRange<UInt32>, _ counts: [Character: Int]) -> Int {
    counts.filter { range.contains($0.key.unicodeScalars.first!.value) }.values.reduce(0, +)
}

/// A theme on the terminal's own background, which no program knows.
private struct UnknownGround: Theme {
    var background: Color = .default
    var foreground: Color = .default
    var accent: Color = .rgb(90, 170, 250)
    var primary: Color = .rgb(200, 120, 60)
}

@Suite("Scenes in finer blocks")
@MainActor
struct MosaicTests {
    @Test func anImageIsDrawnInTheEnvironmentsBlocks() {
        #expect(within(0x1CD00...0x1CDE5, draw(.octants)) > 40)
        #expect(within(0x1FB00...0x1FB3B, draw(.sextants)) > 40)
        let halves = draw(.halves)
        #expect(within(0x1CD00...0x1CDE5, halves) + within(0x1FB00...0x1FB3B, halves) == 0)
        #expect((halves["▀"] ?? 0) > 40)
    }

    @Test func halfBlockShadingStaysTwoPixelsACell() {
        #expect(draw(.octants, .halfBlock) == draw(.halves, .halfBlock))
    }

    @Test func overTheTerminalsOwnGroundTheEdgeIsBlocksNotDots() {
        let dots: ClosedRange<UInt32> = 0x2800...0x28FF
        let halves = within(dots, draw(.halves, theme: UnknownGround()))
        #expect(halves > 40)
        #expect(within(dots, draw(.octants, theme: UnknownGround())) < halves / 4)
        #expect(draw(.octants, .image(.dots)) == draw(.halves, .image(.dots)))
    }
}
