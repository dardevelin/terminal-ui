import Testing
@testable import TerminalUI

private func light(_ value: Float) -> SIMD3<Float> { SIMD3(repeating: value) }

private func samples(_ at: (Int) -> SIMD3<Float>) -> CellSamples {
    var samples = CellSamples()
    for index in 0..<CellSamples.count { samples[index] = at(index) }
    return samples
}

/// How far a drawn cell is from its samples, as the fitter counts it.
private func error(_ mask: Int, _ samples: CellSamples) -> Float {
    var sums = [SIMD3<Float>.zero, .zero], counts: [Float] = [0, 0]
    let seen = (0..<CellSamples.count).map { samples.perceived($0) }
    for index in seen.indices {
        sums[mask >> index & 1] += seen[index]
        counts[mask >> index & 1] += 1
    }
    return seen.indices.reduce(0) { total, index in
        let side = mask >> index & 1
        let off = seen[index] - sums[side] / counts[side]
        return total + (off * off).sum()
    }
}

private struct Generator: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return state ^ (state >> 29)
    }
}

@Suite("Block mosaics")
struct BlockMosaicTests {
    /// Unicode names a sextant or octant by the parts it fills, numbered
    /// across and then down, so the name says what the mask must be.
    @Test(arguments: [
        (BlockMosaic.octants, 0b0000_0100, 0x1CD00 as UInt32), (.octants, 0b0000_0110, 0x1CD01),
        (.octants, 0b0000_0111, 0x1CD02), (.octants, 0b0000_1000, 0x1CD03),
        (.octants, 0b1111_1110, 0x1CDE5), (.octants, 0b0000_1111, 0x2580), (.octants, 0b0101_0101, 0x258C),
        (.octants, 0b1111_1100, 0x2586), (.octants, 0b1100_0000, 0x2582),
        (.octants, 0b0000_0011, 0x1FB82), (.octants, 0b0011_1111, 0x1FB85),
        (.sextants, 0b00_0001, 0x1FB00), (.sextants, 0b11_1110, 0x1FB3B), (.sextants, 0b01_0101, 0x258C),
        (.sextants, 0b10_1010, 0x2590), (.sextants, 0b01_0110, 0x1FB14),
    ])
    func aMaskIsTheGlyphUnicodeNamesByItsParts(mosaic: BlockMosaic, mask: Int, scalar: UInt32) throws {
        #expect(mosaic.scalar(for: mask)?.value == scalar)
    }

    @Test(arguments: [BlockMosaic.sextants, .octants])
    func everyPatternHasAGlyphItselfOrWithItsColoursSwapped(mosaic: BlockMosaic) {
        let full = mosaic.fullMask
        var seen: Set<UInt32> = []
        for mask in 0...full {
            let own = mosaic.scalar(for: mask)
            #expect(own != nil || mosaic.scalar(for: full ^ mask) != nil, "mask \(mask)")
            if let own {
                #expect(seen.insert(own.value).inserted, "U+\(String(own.value, radix: 16)) twice")
                #expect(Character(own).displayWidth == 1)
            }
        }
    }

    @Test func aFlatCellIsASpaceOnItsColour() {
        for mosaic in [BlockMosaic.halves, .sextants, .octants] {
            let cell = mosaic.fit(samples { _ in light(0.5) })
            #expect(cell.character == " ")
            #expect(cell.foreground == nil)
            #expect(cell.background == .rgb(188, 188, 188))
        }
    }

    @Test func aHalfBrightCellIsTheUpperHalfBlockInEveryMosaicThatCanDrawIt() {
        for mosaic in [BlockMosaic.halves, .octants] {
            let cell = mosaic.fit(samples { $0 < 4 ? light(1) : light(0) })
            #expect(cell.character == "▀")
            #expect(cell.foreground == .rgb(255, 255, 255))
            #expect(cell.background == .rgb(0, 0, 0))
        }
    }

    /// The four corner octants stand outside the range terminals drew
    /// first, so they are drawn as their opposites, colours swapped.
    @Test func aLoneCornerIsDrawnAsItsOppositeWithTheColoursSwapped() {
        let cell = BlockMosaic.octants.fit(samples { $0 == 0 ? light(1) : light(0) })
        #expect(cell.character == Character(Unicode.Scalar(0x1CDE5 as UInt32)!))
        #expect(cell.foreground == .rgb(0, 0, 0))
        #expect(cell.background == .rgb(255, 255, 255))
    }

    /// Opposite patterns are one picture; always drawing the same one of
    /// the two keeps a still picture's cells still.
    @Test func oppositePatternsAreDrawnWithOneGlyph() {
        for mask in 1..<BlockMosaic.octants.fullMask {
            let one = BlockMosaic.octants.fit(samples { mask >> $0 & 1 == 1 ? light(1) : light(0) })
            let other = BlockMosaic.octants.fit(samples { mask >> $0 & 1 == 1 ? light(0) : light(1) })
            #expect(one.character == other.character)
            #expect(one.foreground == other.background)
        }
    }

    /// Seven splits along the main axis stand in for all 127.
    @Test func theFitIsCloseToTheBestThereIs() {
        var generator = Generator(state: 7)
        var fitted: Float = 0, best: Float = 0
        for _ in 0..<200 {
            let ends = (0..<2).map { _ in
                SIMD3<Float>(.random(in: 0...1, using: &generator), .random(in: 0...1, using: &generator),
                             .random(in: 0...1, using: &generator))
            }
            let cell = samples { _ in
                let share = Float.random(in: 0...1, using: &generator)
                let noise = SIMD3<Float>.random(in: 0...0.1, using: &generator)
                return ends[0] * share + ends[1] * (1 - share) + noise
            }
            fitted += error(BlockMosaic.octants.split(cell), cell)
            best += (1..<BlockMosaic.octants.fullMask).map { error($0, cell) }.min()!
        }
        #expect(fitted <= best * 1.03, "\(fitted) against \(best)")
    }

    @Test func aShapeOverAnUnknownGroundIsDrawnInBlocksAlone() {
        #expect(BlockMosaic.octants.silhouette(covering: 0b0101_0101) == "▌")
        #expect(BlockMosaic.octants.silhouette(covering: 0b1111_1110) == Character(Unicode.Scalar(0x1CDE5 as UInt32)!))
        // No glyph every octant terminal has, and no ground to swap with.
        #expect(BlockMosaic.octants.silhouette(covering: 0b0000_0001) == "⠁")
        #expect(BlockMosaic.sextants.silhouette(covering: 0b1111_0000) == "\u{1FB39}")
        #expect(BlockMosaic.halves.silhouette(covering: 0b0101_0101) == "⡇")
    }

    // MARK: Which terminals draw them

    @Test(arguments: [
        (["TERM_PROGRAM": "ghostty", "TERM_PROGRAM_VERSION": "1.2.0"], BlockMosaic.octants),
        (["TERM_PROGRAM": "ghostty", "TERM_PROGRAM_VERSION": "1.1.1"], .octants),
        (["TERM_PROGRAM": "ghostty", "TERM_PROGRAM_VERSION": "1.1.0"], .sextants),
        (["TERM_PROGRAM": "rio", "TERM_PROGRAM_VERSION": "0.2.13"], .sextants),
        (["TERM_PROGRAM": "rio", "TERM_PROGRAM_VERSION": "0.2.12"], .halves),
        (["TERM_PROGRAM": "WezTerm", "TERM_PROGRAM_VERSION": "20240203-110809-5046fc22"], .sextants),
        (["TERM_PROGRAM": "WezTerm", "TERM_PROGRAM_VERSION": "20250301-010101-abcdef12"], .octants),
        (["VTE_VERSION": "7800", "TERM": "xterm-256color"], .octants),
        (["VTE_VERSION": "7600", "TERM": "xterm-256color"], .sextants),
        (["VTE_VERSION": "5202", "TERM": "xterm-256color"], .halves),
        (["TERM": "xterm-kitty"], .sextants),
        (["TERM": "xterm-ghostty"], .sextants),
        // Started from another terminal, whose name it leaves in place.
        (["TERM": "xterm-kitty", "TERM_PROGRAM": "ghostty", "TERM_PROGRAM_VERSION": "1.2.0"], .sextants),
        (["TERM": "foot", "TERM_PROGRAM": "Apple_Terminal"], .sextants),
        (["TERM": "xterm-ghostty", "TERM_PROGRAM": "ghostty", "TERM_PROGRAM_VERSION": "1.2.0"], .octants),
        (["TERM_PROGRAM": "iTerm.app", "TERM_PROGRAM_VERSION": "3.6.5"], .halves),
        (["TERM_PROGRAM": "Apple_Terminal", "TERM_PROGRAM_VERSION": "455"], .halves),
        (["TERM_PROGRAM": "tmux", "TERM_PROGRAM_VERSION": "3.5", "VTE_VERSION": "7800"], .halves),
        (["TERM_PROGRAM": "ghostty", "TERM_PROGRAM_VERSION": "1.2.0", "TMUX": "/tmp/tmux-501/default,1,0"], .halves),
        (["TERM_PROGRAM": "ghostty", "TERM_PROGRAM_VERSION": "1.2.0", "TMUX": ""], .octants),
        (["TERM": "xterm-256color"], .halves),
        ([:], .halves),
        (["TERMINALUI_BLOCKS": "octants", "TERM_PROGRAM": "tmux"], .octants),
        (["TERMINALUI_BLOCKS": "halves", "TERM_PROGRAM": "ghostty", "TERM_PROGRAM_VERSION": "1.2.0"], .halves),
        (["TERMINALUI_BLOCKS": "nonsense", "TERM": "xterm-kitty"], .sextants),
    ])
    func aTerminalGetsTheFinestBlocksItIsKnownToDraw(environment: [String: String], mosaic: BlockMosaic) {
        let capabilities = TerminalCapabilities.detect(environment: environment)
        #expect(capabilities.blockMosaic == mosaic)
        #expect(capabilities.detectionLog.contains { $0.probe.hasPrefix("blocks/") })
    }
}
