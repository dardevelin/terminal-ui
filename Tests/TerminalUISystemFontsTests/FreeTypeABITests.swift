import Foundation
import Testing
import TerminalUIRaster
@testable import TerminalUISystemFonts

/// The struct prefixes mirrored from FreeType's headers, laid out by
/// `CStructLayout`, against `offsetof` as a C compiler gives it: the
/// numbers below were printed from FreeType 2.15's `freetype.h` on an LP64
/// system (both the macOS and the Linux targets are LP64), so they hold
/// the layout model to the headers on every platform, FreeType or not.
@Suite("FreeType ABI mirror")
struct FreeTypeLayoutTests {
    @Test("the mirrored fields sit where FreeType's headers put them",
          .enabled(if: MemoryLayout<CLong>.size == 8 && MemoryLayout<UnsafeRawPointer>.size == 8))
    func offsets() {
        let face = FreeTypeABI.face
        #expect(face.offset(of: "face_flags") == 16)
        #expect(face.offset(of: "style_flags") == 24)
        #expect(face.offset(of: "num_glyphs") == 32)
        #expect(face.offset(of: "family_name") == 40)
        #expect(face.offset(of: "num_fixed_sizes") == 56)
        #expect(face.offset(of: "available_sizes") == 64)
        #expect(face.offset(of: "units_per_EM") == 136)
        #expect(face.offset(of: "glyph") == 152)

        let slot = FreeTypeABI.glyphSlot
        #expect(slot.offset(of: "library") == 0)
        #expect(slot.offset(of: "face") == 8)
        #expect(slot.offset(of: "metrics") == 48)
        #expect(slot.offset(of: "advance") == 128)
        #expect(slot.offset(of: "format") == 144)
        #expect(slot.offset(of: "bitmap") == 152)
        #expect(slot.offset(of: "bitmap_left") == 192)
        #expect(slot.offset(of: "bitmap_top") == 196)
        #expect(slot.offset(of: "outline") == 200)

        let bitmap = FreeTypeABI.bitmap
        #expect(bitmap.offset(of: "rows") == 0)
        #expect(bitmap.offset(of: "width") == 4)
        #expect(bitmap.offset(of: "pitch") == 8)
        #expect(bitmap.offset(of: "buffer") == 16)
        #expect(bitmap.offset(of: "num_grays") == 24)
        #expect(bitmap.offset(of: "pixel_mode") == 26)

        let metrics = FreeTypeABI.glyphMetrics
        #expect(metrics.offset(of: "width") == 0)
        #expect(metrics.offset(of: "horiBearingX") == 16)
        #expect(metrics.offset(of: "horiBearingY") == 24)
        #expect(metrics.offset(of: "horiAdvance") == 32)

        #expect(FreeTypeABI.bitmapSize.offset(of: "y_ppem") == 24)
        #expect(FreeTypeABI.bitmapSize.size == 32)
    }
}

#if canImport(Glibc)
@Suite("FreeType through dlopen", .enabled(if: freeTypeRequired || (try? FreeTypeLibrary()) != nil))
struct FreeTypeLibraryTests {
    @Test("the ABI self-test passes on the bundled font, and the mirror reads what the font says")
    func selfTest() throws {
        let library = try FreeTypeLibrary()
        let opened = try library.openFace(path: Bundled.path(.regular))
        let face = try #require(opened)
        try face.verifyABI()
        let font = try Bundled.font()
        #expect(face.unitsPerEm == font.unitsPerEm)
        #expect(face.familyName == "JetBrains Mono")
        #expect(face.glyphCount == font.glyphCount)
        #expect(face.isFixedWidth && face.isScalable && !face.isBold && !face.isItalic)
        let bold = try library.openFace(path: Bundled.path(.bold))
        #expect(bold?.isBold == true && bold?.isItalic == false)
        let boldItalic = try library.openFace(path: Bundled.path(.boldItalic))
        #expect(boldItalic?.isBold == true && boldItalic?.isItalic == true)
    }

    @Test("without libfreetype, the error names the library and what to do instead")
    func missingLibrary() {
        #expect {
            try FreeTypeLibrary(soname: "libfreetype-absent.so.6")
        } throws: { error in
            "\(error)" == "system font rendering on Linux needs FreeType (libfreetype.so.6): install libfreetype6,"
                + " or render with --font bundled"
        }
    }

    @Test("without fontconfig, the font directories are scanned for a monospaced face")
    func directoryScan() throws {
        let library = try FreeTypeLibrary()
        let discovery = try FontDiscovery(library: library, fontconfigSoname: "libfontconfig-absent.so.1",
                                          directories: [Bundled.directory.path])
        #expect(!discovery.usesFontconfig)
        let regular = try discovery.systemFont(.regular)
        #expect(regular?.path == Bundled.path(.regular))
        let bold = try discovery.systemFont(.bold)
        #expect(bold?.path == Bundled.path(.bold))
        let boldItalic = try discovery.systemFont(.boldItalic)
        #expect(boldItalic?.path == Bundled.path(.boldItalic))
        let covering = discovery.fonts(covering: "A")
        #expect(covering.first?.path == Bundled.path(.regular))
        #expect(discovery.fonts(covering: "中").isEmpty)
    }

    @Test("fontconfig finds the system's monospaced font", .enabled(if: freeTypeRequired || systemFontRuns))
    func fontconfig() throws {
        let library = try FreeTypeLibrary()
        let discovery = try FontDiscovery(library: library)
        #expect(discovery.usesFontconfig || !freeTypeRequired, "fontconfig did not load")
        let found = try discovery.systemFont(.regular)
        let regular = try #require(found)
        let opened = try library.openFace(path: regular.path, index: regular.index)
        let face = try #require(opened)
        #expect(face.isFixedWidth, "\(regular.path) is not monospaced")
    }
}
#endif
