#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif
import Testing
@testable import TerminalUIRaster

/// The processor time this thread has used: what a piece of work costs,
/// whatever else shares the machine. A wall clock also counts the time the
/// thread waited for a core, and on three cores under Thread Sanitizer,
/// beside every other test, that was 50 times the work.
private func threadCPUTime() -> Duration {
    var time = timespec()
    clock_gettime(CLOCK_THREAD_CPUTIME_ID, &time)
    return .seconds(time.tv_sec) + .nanoseconds(time.tv_nsec)
}

@Suite("Builtin glyph source")
struct BuiltinGlyphSourceTests {
    private static let goldenCharacters: [(Character, String)] = [("A", "A"), ("g", "g"), ("@", "at"), ("é", "e-acute")]

    // The docs render at 15 px, 1× and 2×. Each golden is a PGM whose
    // comment holds the placement; open one in any viewer, or read the
    // ASCII art a mismatch prints.
    @Test("JetBrains Mono glyphs match their goldens at 15 px, 1× and 2×", arguments: [1, 2])
    func goldens(scale: Int) throws {
        let source = BuiltinGlyphSource(fonts: try BundledFont.fontSet(), size: GlyphSize(pixelsPerEm: 15, scale: scale))
        for (character, name) in Self.goldenCharacters {
            let glyph = try #require(source.glyph(character, style: .regular))
            #expect(glyph.advance == 9 * scale)
            try expectGolden(portableGraymap(glyph), named: "glyph-\(name)-15px@\(scale)x.pgm")
            if scale == 1 { print("\(character) left \(glyph.left) top \(glyph.top)\n\(asciiArt(glyph))") }
        }
    }

    @Test("glyphs sit on the baseline: A's foot on it, g's tail below")
    func placement() throws {
        let source = BuiltinGlyphSource(fonts: try BundledFont.fontSet(), size: GlyphSize(pixelsPerEm: 15))
        let capital = try #require(source.glyph("A", style: .regular))
        #expect(capital.top + capital.height == 0, "A ends on the baseline")
        #expect((-12 ... -10).contains(capital.top), "a cap height of 0.73 em is 11 px")
        let descender = try #require(source.glyph("g", style: .regular))
        #expect(descender.top + descender.height > 2, "g descends")
        #expect(capital.left >= 0 && capital.left + capital.width <= 9, "within its 9 px advance")
    }

    @Test("a space is an empty glyph with an advance; a missing character is nil")
    func spaceAndMissing() throws {
        let source = BuiltinGlyphSource(fonts: try BundledFont.fontSet(), size: GlyphSize(pixelsPerEm: 15))
        let space = try #require(source.glyph(" ", style: .regular))
        #expect(space.width == 0 && space.height == 0 && space.advance == 9)
        #expect(source.glyph("中", style: .regular) == nil)
        #expect(source.glyph("中", style: .bold) == nil)
    }

    // Swift's Character equality is canonical equivalence, so the two
    // spellings of é are one Character, and the cache must not take one
    // for the other: each is asked for first in turn.
    @Test("a base and a mark the font composes draw as the font's precomposed glyph", arguments: FontStyle.allCases)
    func canonicalComposition(style: FontStyle) throws {
        for decomposedFirst in [true, false] {
            let source = BuiltinGlyphSource(fonts: try BundledFont.fontSet(), size: GlyphSize(pixelsPerEm: 15))
            let spellings: [Character] = decomposedFirst ? ["e\u{301}", "\u{E9}"] : ["\u{E9}", "e\u{301}"]
            let first = try #require(source.glyph(spellings[0], style: style))
            let second = try #require(source.glyph(spellings[1], style: style))
            #expect(first == second, "\(style)")
            #expect(first != source.glyph("e", style: style))
        }
        // Marks out of canonical order compose as they would in order:
        // ệ is e, dot below (class 220), circumflex (class 230).
        let source = BuiltinGlyphSource(fonts: try BundledFont.fontSet(), size: GlyphSize(pixelsPerEm: 15))
        let precomposed = try #require(source.glyph("\u{1EC7}", style: style))
        #expect(source.glyph("e\u{302}\u{323}", style: style) == precomposed)
    }

    // JetBrains Mono's marks have no advance and draw left of their
    // origin, over the glyph before them: its own é is e with the acute's
    // outline 610 units right, its advance plus a 10-unit nudge.
    @Test("a mark with no precomposed form is drawn over its base, on the pen the base leaves")
    func markOverItsBase() throws {
        let fonts = try BundledFont.fontSet()
        let source = BuiltinGlyphSource(fonts: fonts, size: GlyphSize(pixelsPerEm: 15))
        let base = try #require(source.glyph("q", style: .regular))
        let accented = try #require(source.glyph("q\u{301}", style: .regular))
        #expect(accented.advance == base.advance)
        #expect(accented.top < base.top - 1, "the acute's ink is above the q")
        #expect(accented.left >= 0 && accented.left + accented.width <= base.advance,
                "the acute lands in the q's own cell: \(accented.left)…\(accented.left + accented.width)")

        let below = try #require(source.glyph("x\u{323}", style: .regular))
        let plain = try #require(source.glyph("x", style: .regular))
        #expect(below.top + below.height > plain.top + plain.height + 1, "the dot is below the baseline")

        // Drawn as the font's outlines joined: the q's and the acute's
        // moved by the q's advance, rasterized once.
        let font = fonts.regular
        let q = try #require(font.glyphID(for: "q")), acute = try #require(font.glyphID(for: "\u{301}"))
        var outline = try font.outline(ofGlyph: q)
        let shift = try font.advanceWidth(ofGlyph: q) - font.advanceWidth(ofGlyph: acute)
        for contour in try font.outline(ofGlyph: acute).contours {
            outline.append(contour: contour.map { OutlinePoint($0.x + shift, $0.y, onCurve: $0.isOnCurve) })
        }
        let expected = BuiltinGlyphSource.rasterize(outline, of: font, advance: try font.advanceWidth(ofGlyph: q),
                                                    size: GlyphSize(pixelsPerEm: 15), synthesis: [])
        #expect(accented == expected)
    }

    @Test("a cluster with a mark the font lacks has no glyph, so the missing-glyph policy decides")
    func missingMark() throws {
        let source = BuiltinGlyphSource(fonts: try BundledFont.fontSet(), size: GlyphSize(pixelsPerEm: 15))
        #expect(source.glyph("e\u{331}", style: .regular) == nil, "JetBrains Mono has no macron below")
        #expect(source.glyph("e\u{301}\u{331}", style: .regular) == nil)
        #expect(source.glyph("e\u{331}", style: .bold) == nil)
    }

    // An emoji sequence needs a shaping engine; without one the cluster
    // is its base, a variation selector or keycap included.
    @Test("an emoji sequence draws its first scalar, as before")
    func emojiSequence() throws {
        let source = BuiltinGlyphSource(fonts: try BundledFont.fontSet(), size: GlyphSize(pixelsPerEm: 15))
        #expect(source.glyph("1\u{FE0F}\u{20E3}", style: .regular) == source.glyph("1", style: .regular))
        #expect(source.glyph("\u{2764}\u{FE0F}", style: .regular) == source.glyph("\u{2764}", style: .regular))
        #expect(source.glyph("\u{1F44D}\u{1F3FD}", style: .regular) == nil)
    }

    @Test("each style draws from its own file when the set has it")
    func stylesFromFiles() throws {
        let fonts = try BundledFont.fontSet()
        let source = BuiltinGlyphSource(fonts: fonts, size: GlyphSize(pixelsPerEm: 15))
        for style in FontStyle.allCases {
            let font = try BundledFont.font(style)
            let expected = try BuiltinGlyphSource.draw(glyph: #require(font.glyphID(for: "R")), of: font,
                                                       size: GlyphSize(pixelsPerEm: 15), synthesis: [])
            #expect(source.glyph("R", style: style) == expected, "\(style)")
        }
        let drawn = Set(FontStyle.allCases.map { coverage(of: source.glyph("R", style: $0)) })
        #expect(drawn.count == 4, "four different faces")
    }

    @Test("a style without its file is synthesized from regular")
    func synthesizedStyles() throws {
        let regularOnly = BuiltinGlyphSource(fonts: FontSet(regular: try BundledFont.font()), size: GlyphSize(pixelsPerEm: 15))
        let regular = try #require(regularOnly.glyph("l", style: .regular))
        let bold = try #require(regularOnly.glyph("l", style: .bold))
        let italic = try #require(regularOnly.glyph("l", style: .italic))
        let boldItalic = try #require(regularOnly.glyph("l", style: .boldItalic))
        func ink(_ glyph: GlyphBitmap) -> Int { coverage(of: glyph).reduce(0) { $0 + Int($1) } }
        #expect(ink(bold) > ink(regular) * 5 / 4, "bold carries more ink")
        #expect(bold.advance == regular.advance, "and keeps the cell's advance")
        // The shear moves a row right by 17/80 of its height: the top row's
        // ink by about 2.1 px more than the bottom row's, over 10 rows.
        func lean(_ glyph: GlyphBitmap) -> Double {
            let pixels = coverage(of: glyph)
            func centre(_ row: Int) -> Double {
                let weights = (0..<glyph.width).map { Double(pixels[row * glyph.width + $0]) }
                return zip(weights, 0...).reduce(0) { $0 + $1.0 * Double($1.1) } / weights.reduce(0, +)
            }
            return centre(0) - centre(glyph.height - 1)
        }
        let slant = lean(italic) - lean(regular)
        #expect((1.6...2.6).contains(slant), "italic leans: \(slant) px")
        #expect(abs(ink(italic) - ink(regular)) < ink(regular) / 20, "a shear keeps the area")
        #expect(ink(boldItalic) > ink(italic) * 5 / 4)
        #expect(abs(lean(boldItalic) - lean(bold) - slant) < 0.5)
    }

    @Test("bold italic falls back to the bold file, slanted, before regular")
    func partialFamily() throws {
        let fonts = FontSet(regular: try BundledFont.font(), bold: try BundledFont.font(.bold))
        let source = BuiltinGlyphSource(fonts: fonts, size: GlyphSize(pixelsPerEm: 15))
        let bold = try BundledFont.font(.bold)
        let expected = try BuiltinGlyphSource.draw(glyph: #require(bold.glyphID(for: "R")), of: bold,
                                                   size: GlyphSize(pixelsPerEm: 15), synthesis: .italic)
        #expect(source.glyph("R", style: .boldItalic) == expected)
    }

    @Test("a source draws a glyph once and keeps it")
    func cache() throws {
        let source = BuiltinGlyphSource(fonts: try BundledFont.fontSet(), size: GlyphSize(pixelsPerEm: 15))
        let first = source.glyph("Q", style: .italic)
        #expect(source.cachedGlyphCount == 1)
        #expect(source.glyph("Q", style: .italic) == first)
        _ = source.glyph("中", style: .italic)
        _ = source.glyph("中", style: .italic)
        #expect(source.cachedGlyphCount == 2, "a missing glyph is remembered too")
    }

    // The budget the plan states is well under a second for the printable
    // ASCII set in a debug build; this holds it to that, and prints the
    // time so a slowdown shows before it fails. Measured in this thread's
    // processor time: about 11 ms here, 55 ms under Thread Sanitizer.
    @Test("drawing printable ASCII at 15 px takes well under a second")
    func speed() throws {
        let fonts = try BundledFont.fontSet()
        var drawn = 0
        let start = threadCPUTime()
        for style in [FontStyle.regular, .bold] {
            let source = BuiltinGlyphSource(fonts: fonts, size: GlyphSize(pixelsPerEm: 15))
            for code in UInt8(0x20)...0x7E where source.glyph(Character(Unicode.Scalar(code)), style: style) != nil {
                drawn += 1
            }
        }
        let elapsed = threadCPUTime() - start
        print("drew \(drawn) glyphs (printable ASCII, regular and bold) at 15 px in \(elapsed) of processor time")
        #expect(drawn == 2 * 95)
        #expect(elapsed < .seconds(1))
    }
}

@Suite("An unshaped cluster's spellings")
struct UnshapedClusterTests {
    @Test("a base and its marks: composed first, then as written; anything else: its first scalar")
    func spellings() {
        #expect(UnshapedCluster.spellings(of: "e\u{301}") == [["\u{E9}"], ["e", "\u{301}"]])
        #expect(UnshapedCluster.spellings(of: "\u{E9}") == [["\u{E9}"]])
        // NFC reorders by combining class before it composes.
        #expect(UnshapedCluster.spellings(of: "q\u{301}\u{323}") == [["q", "\u{323}", "\u{301}"], ["q", "\u{301}", "\u{323}"]])
        // A singleton decomposition is not applied to a lone scalar.
        #expect(UnshapedCluster.spellings(of: "\u{212B}") == [["\u{212B}"]])
        // Conjoining jamo compose to their syllable; uncomposed, they are
        // letters, not marks, and fall back to the first.
        #expect(UnshapedCluster.spellings(of: "\u{1100}\u{1161}") == [["\u{AC00}"], ["\u{1100}"]])
        #expect(UnshapedCluster.spellings(of: "1\u{FE0F}\u{20E3}") == [["1"]])
        #expect(UnshapedCluster.spellings(of: "\u{1F44D}\u{1F3FD}") == [["\u{1F44D}"]])
        #expect(UnshapedCluster.spellings(of: "\u{1F468}\u{200D}\u{1F469}") == [["\u{1F468}"]])
        #expect(UnshapedCluster.spellings(of: "\u{20}\u{20E3}") == [[" ", "\u{20E3}"]])
    }
}
