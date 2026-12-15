import Foundation
import Testing
import TerminalUIRaster
@testable import TerminalUISystemFonts

// A system engine's pixels depend on the engine's version — FreeType's
// varies by distribution, CoreText's by macOS release — so these tests
// hold it to properties a terminal's text must have, not to bytes.

@Suite("System glyph source", .enabled(if: systemEngineRuns))
struct SystemGlyphSourceTests {
    static let sizes = [GlyphSize(pixelsPerEm: 15), GlyphSize(pixelsPerEm: 15, scale: 2)]

    /// The bundled font, drawn by the system engine and by the builtin one,
    /// is the same font twice: the two may anti-alias differently, but
    /// their ink must mostly coincide.
    @Test("the bundled font drawn by the system engine covers what the builtin engine does", arguments: sizes)
    func agreesWithTheBuiltinEngine(size: GlyphSize) throws {
        let system = try SystemGlyphSource(.files(Bundled.files), size: size)
        let builtin = try Bundled.builtin(size: size)
        var (intersection, union) = (0, 0)
        var worst: (character: Character, score: Double)?
        for character in printableASCII {
            let drawn = try #require(system.glyph(character, style: .regular), "the system engine has no \(character)")
            let reference = try #require(builtin.glyph(character, style: .regular))
            #expect(drawn.advance == reference.advance, "\(character)'s advance")
            let glyph = overlap(drawn, reference)
            intersection += glyph.intersection
            union += glyph.union
            let score = Double(glyph.intersection) / Double(max(glyph.union, 1))
            if score < worst?.score ?? 2 { worst = (character, score) }
        }
        let score = Double(intersection) / Double(union)
        #expect(score >= 0.85, "IoU \(score) over ASCII; the worst glyph \(worst.map { "\($0.character) at \($0.score)" } ?? "")")
    }

    @Test("every style of the bundled font agrees with the builtin engine's", arguments: FontStyle.allCases)
    func stylesAgree(style: FontStyle) throws {
        let size = GlyphSize(pixelsPerEm: 15, scale: 2)
        let system = try SystemGlyphSource(.files(Bundled.files), size: size)
        let builtin = try Bundled.builtin(size: size)
        var (intersection, union) = (0, 0)
        for character in printableASCII {
            let glyph = overlap(try #require(system.glyph(character, style: style)),
                                try #require(builtin.glyph(character, style: style)))
            intersection += glyph.intersection
            union += glyph.union
        }
        #expect(Double(intersection) / Double(union) >= 0.85, "\(style)")
    }

    @Test("a style the files lack is synthesized as the builtin engine synthesizes it",
          arguments: [FontStyle.bold, .italic, .boldItalic])
    func synthesisAgrees(style: FontStyle) throws {
        let size = GlyphSize(pixelsPerEm: 15, scale: 2)
        let system = try SystemGlyphSource(.files(SystemFontFiles(regular: Bundled.path(.regular))), size: size)
        let builtin = BuiltinGlyphSource(fonts: FontSet(regular: try Bundled.font()), size: size)
        var (intersection, union) = (0, 0)
        for character in printableASCII {
            let glyph = overlap(try #require(system.glyph(character, style: style)),
                                try #require(builtin.glyph(character, style: style)))
            intersection += glyph.intersection
            union += glyph.union
        }
        #expect(Double(intersection) / Double(union) >= 0.85, "synthesized \(style)")
        let regular = try #require(system.glyph("l", style: .regular))
        let styled = try #require(system.glyph("l", style: style))
        #expect(regular != styled, "\(style) l is the regular l")
    }

    @Test("the cell's advance is the font's own, in its units", arguments: [false, true])
    func cellAdvance(system font: Bool) throws {
        guard !font || systemFontRuns else { return }
        let source = try SystemGlyphSource(font ? .system : .files(Bundled.files), size: GlyphSize(pixelsPerEm: 15))
        let advance = try #require(source.cellAdvance)
        if !font { #expect(advance.units == 600 && advance.unitsPerEm == 1000) }
        let zero = try #require(source.glyph("0", style: .regular))
        #expect(zero.advance == (2 * advance.units * 15 + advance.unitsPerEm) / (2 * advance.unitsPerEm))
    }

    // CoreText shapes the cluster through the font's own tables; FreeType
    // shapes nothing, and draws what UnshapedCluster spells, as the
    // builtin engine does. Either way the accent is there, where the
    // builtin engine puts it.
    @Test("a combining mark is drawn over its base, and a mark the font lacks leaves no glyph", arguments: sizes)
    func combiningMarks(size: GlyphSize) throws {
        let system = try SystemGlyphSource(.files(Bundled.files), size: size)
        let builtin = try Bundled.builtin(size: size)
        func score(_ first: GlyphBitmap, _ second: GlyphBitmap) -> Double {
            let glyph = overlap(first, second)
            return Double(glyph.intersection) / Double(max(glyph.union, 1))
        }
        for style in FontStyle.allCases {
            let decomposed = try #require(system.glyph("e\u{301}", style: style), "\(style)")
            let precomposed = try #require(system.glyph("\u{E9}", style: style))
            #expect(score(decomposed, precomposed) >= 0.85, "\(style) e + U+0301 against é")

            let accented = try #require(system.glyph("q\u{301}", style: style), "\(style)")
            let base = try #require(system.glyph("q", style: style))
            #expect(accented.advance == base.advance)
            let (accentBox, baseBox) = (try #require(inkBox(accented)), try #require(inkBox(base)))
            #expect(accentBox.top < baseBox.top - size.scale, "\(style): ink above the q")
            let reference = try #require(builtin.glyph("q\u{301}", style: style))
            #expect(score(accented, reference) >= 0.85, "\(style) q + U+0301 against the builtin engine")
        }
        #expect(system.glyph("e\u{331}", style: .regular) == nil, "JetBrains Mono has no macron below")
    }

    @Test("a missing character is nil, and a space has an advance and no ink")
    func missingAndSpace() throws {
        let source = try SystemGlyphSource(.files(Bundled.files), size: GlyphSize(pixelsPerEm: 15))
        #expect(source.glyph("\u{10FFFD}", style: .regular) == nil)
        #expect(source.glyph("中", style: .regular) == nil, "JetBrains Mono has no CJK")
        let space = try #require(source.glyph(" ", style: .regular))
        #expect(space.advance == 9)
        #expect(inkBox(space) == nil)
    }

    @Test("a file that is not a font is refused, naming it")
    func unreadableFile() throws {
        let path = Bundled.directory.appendingPathComponent("OFL.txt").path
        #expect {
            try SystemGlyphSource(.files(SystemFontFiles(regular: path)), size: GlyphSize(pixelsPerEm: 15))
        } throws: { error in
            "\(error)".contains("OFL.txt")
        }
        #expect {
            try SystemGlyphSource(.files(SystemFontFiles(regular: "/nonexistent/font.ttf")), size: GlyphSize(pixelsPerEm: 15))
        } throws: { error in
            "\(error)".contains("/nonexistent/font.ttf")
        }
    }
}

/// The properties of the system's own font, whichever it is on this
/// machine: Menlo on a stock Mac, DejaVu Sans Mono in the swift:6.2 image.
@Suite("System font", .enabled(if: systemEngineRuns && systemFontRuns))
struct SystemFontTests {
    static let fonts: [SystemGlyphSource.Font] = [.system, .files(Bundled.files)]

    /// A terminal draws every glyph in its own cell: ink that strays into
    /// the next cell or row would draw over its neighbour's.
    @Test("every ASCII glyph's ink stays within its cell, in every style", arguments: fonts)
    func inkWithinItsCell(font: SystemGlyphSource.Font) throws {
        for size in SystemGlyphSourceTests.sizes {
            let source = try SystemGlyphSource(font, size: size)
            let pixelsPerEm = size.pixelsPerEm * size.scale
            let room = rowRoom(pixelsPerEm: pixelsPerEm)
            for style in FontStyle.allCases {
                for character in printableASCII {
                    let glyph = try #require(source.glyph(character, style: style), "\(source.name) has no \(character)")
                    guard let box = inkBox(glyph, threshold: 64) else { continue }
                    // A font may reach a little past its advance (JetBrains
                    // Mono Bold's & does, by its own outline), and a
                    // terminal lets it: a pixel per scale either side.
                    let lean = size.scale
                    #expect(box.left >= -lean && box.right <= glyph.advance + lean,
                            "\(source.name) \(style) \(character) at \(pixelsPerEm) px: ink \(box), advance \(glyph.advance)")
                    #expect(box.top >= -room.above && box.bottom <= room.below,
                            "\(source.name) \(style) \(character) at \(pixelsPerEm) px: ink \(box), row \(room)")
                }
            }
        }
    }

    /// Letters that stand on the baseline end on one row, capitals that
    /// reach the cap height start on one, and descenders go below it.
    @Test("glyphs share one baseline and one cap height", arguments: fonts)
    func consistentBaseline(font: SystemGlyphSource.Font) throws {
        for size in SystemGlyphSourceTests.sizes {
            let source = try SystemGlyphSource(font, size: size)
            func box(_ character: Character) throws -> InkBox {
                let glyph = try #require(source.glyph(character, style: .regular), "\(source.name) has no \(character)")
                return try #require(inkBox(glyph, threshold: 128), "\(character) has no ink")
            }
            let flat: [Character] = Array("HEFIKLMNTXZhiklmnrxz")
            let bottoms = try Set(flat.map { try box($0).bottom })
            #expect(bottoms.count == 1, "\(source.name) at \(size): flat letters end on rows \(bottoms.sorted())")
            #expect(bottoms.allSatisfy { abs($0) <= size.scale }, "\(source.name): the baseline is at \(bottoms.sorted())")
            let capitals = try Set(Array("HEFIKLNTXZ").map { try box($0).top })
            #expect(capitals.count == 1, "\(source.name) at \(size): capitals start on rows \(capitals.sorted())")
            for descender in "gjpqy" {
                #expect(try box(descender).bottom > (bottoms.first ?? 0) + size.scale, "\(source.name): \(descender)")
            }
        }
    }

    @Test("the system font has bold, drawn heavier than regular")
    func bold() throws {
        let source = try SystemGlyphSource(.system, size: GlyphSize(pixelsPerEm: 15, scale: 2))
        func weight(_ style: FontStyle) throws -> Int {
            let glyph = try #require(source.glyph("H", style: style))
            guard case .coverage(let coverage) = glyph.pixels else { return 0 }
            return coverage.reduce(0) { $0 + Int($1) }
        }
        let (bold, regular) = (try weight(.bold), try weight(.regular))
        #expect(bold > regular, "\(source.name)")
    }
}

/// The cascade: whatever installed font has a character the configured
/// fonts lack.
@Suite("System font cascade", .enabled(if: systemEngineRuns && systemFontRuns))
struct SystemCascadeTests {
    @Test("the cascade draws a character the bundled font lacks, and nothing for one no font has")
    func cascade() throws {
        let cascade = try SystemGlyphSource(.cascade, size: GlyphSize(pixelsPerEm: 15))
        let bundled = try Bundled.font()
        // DejaVu, in the swift:6.2 image, has the first; a Mac has all.
        let candidates: [Character] = ["☸", "♔", "中"]
        let lacking = candidates.filter { character in
            bundled.glyphID(for: character.unicodeScalars.first!) == nil
        }
        let drawn = lacking.compactMap { cascade.glyph($0, style: .regular) }
        #expect(!drawn.isEmpty, "the cascade drew none of \(lacking)")
        #expect(drawn.allSatisfy { inkBox($0) != nil })
        #expect(cascade.glyph("\u{10FFFD}", style: .regular) == nil, "a private-use code point no font has")
    }

    #if canImport(CoreText)
    // Apple Color Emoji ships with every macOS; the swift:6.2 image has no
    // colour font, so there this is the Mac's alone.
    @Test("an emoji comes from the cascade in its own colours, a sequence shaped as one")
    func colourEmoji() throws {
        let cascade = try SystemGlyphSource(.cascade, size: GlyphSize(pixelsPerEm: 15))
        let emoji = try #require(cascade.glyph("😀", style: .regular))
        guard case .premultipliedRGBA(let colours) = emoji.pixels else {
            Issue.record("the emoji is coverage, not colour")
            return
        }
        #expect(colours.count == emoji.width * emoji.height * 4)
        let toned = try #require(cascade.glyph("👍🏽", style: .regular))
        let plain = try #require(cascade.glyph("👍", style: .regular))
        #expect(toned != plain, "the skin tone modifier was dropped")
        #expect(toned.advance == plain.advance, "a sequence is one glyph, not two")
    }
    #endif
}

@Suite("Joining a mark's bitmap to its base's")
struct OverlaidGlyphTests {
    @Test("the images are joined on one pen, ink over ink drawn as one colour twice, the base's advance kept")
    func overlaid() {
        let base = GlyphBitmap(width: 2, height: 1, left: 1, top: -1, advance: 9, pixels: .coverage([255, 128]))
        let mark = GlyphBitmap(width: 2, height: 2, left: 2, top: -3, advance: 0, pixels: .coverage([10, 20, 128, 0]))
        let joined = base.overlaid(by: mark)
        #expect(joined == GlyphBitmap(width: 3, height: 3, left: 1, top: -3, advance: 9,
                                      pixels: .coverage([0, 10, 20,
                                                         0, 128, 0,
                                                         255, 128, 0])))
        // Overlapping: 128 + 128·(255 − 128)/255, rounded, is 192.
        let over = base.overlaid(by: GlyphBitmap(width: 1, height: 1, left: 2, top: -1, advance: 0, pixels: .coverage([128])))
        #expect(over.pixels == .coverage([255, 192]))
        let empty = GlyphBitmap(width: 0, height: 0, left: 0, top: 0, advance: 0, pixels: .coverage([]))
        #expect(base.overlaid(by: empty) == base)
        #expect(empty.overlaid(by: base).pixels == base.pixels && empty.overlaid(by: base).advance == 0)
    }
}
