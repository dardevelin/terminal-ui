#if canImport(Glibc)
import Glibc
import TerminalUIRaster

/// A shared library opened with `dlopen`, closed when released.
final class SharedLibrary {
    let soname: String
    private let handle: UnsafeMutableRawPointer

    /// Nil when the dynamic linker finds no such library.
    init?(_ soname: String) {
        guard let handle = dlopen(soname, RTLD_NOW | RTLD_LOCAL) else { return nil }
        self.soname = soname
        self.handle = handle
    }

    deinit { dlclose(handle) }

    /// The function `name`, as the C type `type`; throws naming it when the
    /// library does not export it.
    func function<Function>(_ name: String, as type: Function.Type) throws(SystemFontError) -> Function {
        guard let address = dlsym(handle, name) else {
            throw SystemFontError("\(soname) has no \(name): render with --font bundled")
        }
        return unsafeBitCast(address, to: type)
    }
}

/// FreeType's constants, from `freetype.h` and `ftimage.h`: values fixed
/// since FreeType 2.0 (`FT_LOAD_COLOR` since 2.5).
enum FreeTypeConstant {
    static let loadNoScale: Int32 = 1 << 0
    static let loadNoHinting: Int32 = 1 << 1
    static let loadRender: Int32 = 1 << 2
    static let loadNoBitmap: Int32 = 1 << 3
    static let loadColor: Int32 = 1 << 20

    static let faceScalable = 1 << 0
    static let faceFixedSizes = 1 << 1
    static let faceFixedWidth = 1 << 2
    static let faceColor = 1 << 14

    static let styleItalic = 1 << 0
    static let styleBold = 1 << 1

    /// `FT_RENDER_MODE_NORMAL`: 8-bit anti-aliased coverage.
    static let renderNormal: UInt32 = 0

    /// `FT_IMAGE_TAG`s: four characters, big-endian, in an enum.
    static let formatOutline: UInt32 = 0x6F75_746C   // 'outl'
    static let formatBitmap: UInt32 = 0x6269_7473    // 'bits'

    static let pixelModeMono: UInt8 = 1
    static let pixelModeGray: UInt8 = 2
    static let pixelModeBGRA: UInt8 = 7
    static let grayLevels: UInt16 = 256

    /// 16.16 and 26.6 fixed point.
    static let fixedOne = 1 << 16
    static let subpixelsPerPixel = 64
}

/// The FreeType entry points the engine calls, bound with `dlsym`.
struct FreeTypeFunctions {
    let initFreeType: @convention(c) (UnsafeMutablePointer<OpaquePointer?>) -> Int32
    let doneFreeType: @convention(c) (OpaquePointer) -> Int32
    let libraryVersion: @convention(c) (OpaquePointer, UnsafeMutablePointer<Int32>, UnsafeMutablePointer<Int32>,
                                        UnsafeMutablePointer<Int32>) -> Void
    let newFace: @convention(c) (OpaquePointer, UnsafePointer<CChar>, CLong, UnsafeMutablePointer<OpaquePointer?>) -> Int32
    let doneFace: @convention(c) (OpaquePointer) -> Int32
    let setPixelSizes: @convention(c) (OpaquePointer, UInt32, UInt32) -> Int32
    let selectSize: @convention(c) (OpaquePointer, Int32) -> Int32
    let getCharIndex: @convention(c) (OpaquePointer, CUnsignedLong) -> UInt32
    let loadGlyph: @convention(c) (OpaquePointer, UInt32, Int32) -> Int32
    let renderGlyph: @convention(c) (UnsafeMutableRawPointer, UInt32) -> Int32
    let setTransform: @convention(c) (OpaquePointer, UnsafeMutableRawPointer?, UnsafeMutableRawPointer?) -> Void
    let outlineEmboldenXY: @convention(c) (UnsafeMutableRawPointer, CLong, CLong) -> Int32
    let outlineTranslate: @convention(c) (UnsafeMutableRawPointer, CLong, CLong) -> Void
    let getAdvance: @convention(c) (OpaquePointer, UInt32, Int32, UnsafeMutablePointer<CLong>) -> Int32

    init(_ library: SharedLibrary) throws(SystemFontError) {
        initFreeType = try library.function("FT_Init_FreeType", as: type(of: initFreeType))
        doneFreeType = try library.function("FT_Done_FreeType", as: type(of: doneFreeType))
        libraryVersion = try library.function("FT_Library_Version", as: type(of: libraryVersion))
        newFace = try library.function("FT_New_Face", as: type(of: newFace))
        doneFace = try library.function("FT_Done_Face", as: type(of: doneFace))
        setPixelSizes = try library.function("FT_Set_Pixel_Sizes", as: type(of: setPixelSizes))
        selectSize = try library.function("FT_Select_Size", as: type(of: selectSize))
        getCharIndex = try library.function("FT_Get_Char_Index", as: type(of: getCharIndex))
        loadGlyph = try library.function("FT_Load_Glyph", as: type(of: loadGlyph))
        renderGlyph = try library.function("FT_Render_Glyph", as: type(of: renderGlyph))
        setTransform = try library.function("FT_Set_Transform", as: type(of: setTransform))
        outlineEmboldenXY = try library.function("FT_Outline_EmboldenXY", as: type(of: outlineEmboldenXY))
        outlineTranslate = try library.function("FT_Outline_Translate", as: type(of: outlineTranslate))
        getAdvance = try library.function("FT_Get_Advance", as: type(of: getAdvance))
    }
}

/// FreeType, loaded from `libfreetype.so.6` when the engine is first
/// asked for: no header and no `systemLibrary` target, so building the
/// package needs no FreeType at all, and only `--font system` needs it at
/// run time. A face's fields are read through the mirrored struct prefixes
/// of `FreeTypeABI`, which every face is checked against as it opens until
/// one has been checked in full.
final class FreeTypeLibrary {
    static let soname = "libfreetype.so.6"
    static let missingMessage = "system font rendering on Linux needs FreeType (libfreetype.so.6): install libfreetype6,"
        + " or render with --font bundled"

    let functions: FreeTypeFunctions
    let handle: OpaquePointer
    let version: String
    private let shared: SharedLibrary
    /// Whether a face has passed every check, a drawn glyph's included.
    fileprivate(set) var isVerified = false

    init(soname: String = FreeTypeLibrary.soname) throws(SystemFontError) {
        guard let shared = SharedLibrary(soname) else { throw SystemFontError(Self.missingMessage) }
        let functions = try FreeTypeFunctions(shared)
        var handle: OpaquePointer?
        let error = functions.initFreeType(&handle)
        guard error == 0, let handle else { throw SystemFontError("FreeType did not start (error \(error))") }
        var (major, minor, patch): (Int32, Int32, Int32) = (0, 0, 0)
        functions.libraryVersion(handle, &major, &minor, &patch)
        guard major == 2 else {
            _ = functions.doneFreeType(handle)
            throw SystemFontError("\(soname) is FreeType \(major).\(minor).\(patch); the engine reads FreeType 2's"
                + " structs: render with --font bundled")
        }
        self.shared = shared
        self.functions = functions
        self.handle = handle
        version = "\(major).\(minor).\(patch)"
    }

    deinit { _ = functions.doneFreeType(handle) }

    /// The face at `index` of the file; nil when FreeType reads no font
    /// there. Throws when the face does not match the mirrored structs.
    func openFace(path: String, index: Int = 0) throws(SystemFontError) -> FreeTypeFace? {
        var face: OpaquePointer?
        guard functions.newFace(handle, path, CLong(index), &face) == 0, let face else { return nil }
        let opened = FreeTypeFace(library: self, face: face, path: path, index: index)
        if !isVerified { try opened.verifyABI() }
        return opened
    }
}

/// One face of a font file, opened by FreeType.
final class FreeTypeFace {
    let library: FreeTypeLibrary
    let path: String
    let index: Int
    private let face: OpaquePointer
    /// The strike a bitmap-only face draws at, in pixels per em, when it
    /// is not the size asked for.
    private var strikePixelsPerEm: Int?
    private var pixelsPerEm = 0

    fileprivate init(library: FreeTypeLibrary, face: OpaquePointer, path: String, index: Int) {
        self.library = library
        self.face = face
        self.path = path
        self.index = index
    }

    deinit { _ = library.functions.doneFace(face) }

    // MARK: - Fields

    private var record: UnsafeRawPointer { UnsafeRawPointer(face) }

    private func field<Value>(_ name: String, as type: Value.Type) -> Value {
        record.load(fromByteOffset: FreeTypeABI.face.offset(of: name), as: type)
    }

    var faceCount: Int { field("num_faces", as: CLong.self) }
    var glyphCount: Int { field("num_glyphs", as: CLong.self) }
    var unitsPerEm: Int { Int(field("units_per_EM", as: UInt16.self)) }
    private var faceFlags: Int { field("face_flags", as: CLong.self) }
    private var styleFlags: Int { field("style_flags", as: CLong.self) }
    var isScalable: Bool { faceFlags & FreeTypeConstant.faceScalable != 0 }
    var isFixedWidth: Bool { faceFlags & FreeTypeConstant.faceFixedWidth != 0 }
    var hasColour: Bool { faceFlags & FreeTypeConstant.faceColor != 0 }
    /// Whether a combining mark can be drawn over a base: only an outline
    /// can be moved to where the mark goes.
    var drawsMarks: Bool { isScalable && !hasColour }
    var isBold: Bool { styleFlags & FreeTypeConstant.styleBold != 0 }
    var isItalic: Bool { styleFlags & FreeTypeConstant.styleItalic != 0 }
    var familyName: String {
        field("family_name", as: UnsafePointer<CChar>?.self).map { String(cString: $0) } ?? ""
    }

    private var slot: UnsafeMutableRawPointer? { field("glyph", as: UnsafeMutableRawPointer?.self) }

    private func slotField<Value>(_ slot: UnsafeMutableRawPointer, _ offset: Int, as type: Value.Type) -> Value {
        UnsafeRawPointer(slot).load(fromByteOffset: offset, as: type)
    }

    private static let slotMetrics = FreeTypeABI.glyphSlot.offset(of: "metrics")
    private static let slotBitmap = FreeTypeABI.glyphSlot.offset(of: "bitmap")

    private func metric(_ slot: UnsafeMutableRawPointer, _ name: String) -> Int {
        slotField(slot, Self.slotMetrics + FreeTypeABI.glyphMetrics.offset(of: name), as: CLong.self)
    }

    private func bitmapField<Value>(_ slot: UnsafeMutableRawPointer, _ name: String, as type: Value.Type) -> Value {
        slotField(slot, Self.slotBitmap + FreeTypeABI.bitmap.offset(of: name), as: type)
    }

    // MARK: - Glyphs

    func glyphIndex(_ scalar: Unicode.Scalar) -> UInt32? {
        let index = library.functions.getCharIndex(face, CUnsignedLong(scalar.value))
        return index == 0 ? nil : index
    }

    /// The glyph's advance in font units.
    func unscaledAdvance(_ index: UInt32) -> Int? {
        var advance: CLong = 0
        guard library.functions.getAdvance(face, index, FreeTypeConstant.loadNoScale, &advance) == 0 else { return nil }
        return advance
    }

    /// Draws at `pixelsPerEm` from now on. A face of bitmap strikes alone
    /// (a colour emoji font) draws at its strike nearest above, else its
    /// largest, and its glyphs are shrunk to the size.
    func setSize(pixelsPerEm: Int) {
        self.pixelsPerEm = pixelsPerEm
        if isScalable {
            _ = library.functions.setPixelSizes(face, 0, UInt32(pixelsPerEm))
            strikePixelsPerEm = nil
            return
        }
        let sizes = field("available_sizes", as: UnsafeRawPointer?.self)
        let count = Int(field("num_fixed_sizes", as: Int32.self))
        guard let sizes, count > 0 else { return }
        let strikes = (0..<count).map { strike in
            sizes.load(fromByteOffset: strike * FreeTypeABI.bitmapSize.size + FreeTypeABI.bitmapSize.offset(of: "y_ppem"),
                       as: CLong.self) / FreeTypeConstant.subpixelsPerPixel
        }
        let chosen = strikes.indices.filter { strikes[$0] >= pixelsPerEm }.min { strikes[$0] < strikes[$1] }
            ?? strikes.indices.max { strikes[$0] < strikes[$1] } ?? 0
        _ = library.functions.selectSize(face, Int32(chosen))
        strikePixelsPerEm = strikes[chosen] > pixelsPerEm ? strikes[chosen] : nil
    }

    private var loadFlags: Int32 {
        // Unhinted, as CoreText draws: the outline's own shape, anti-aliased.
        var flags = FreeTypeConstant.loadNoHinting
        if hasColour {
            flags |= FreeTypeConstant.loadColor
        } else if isScalable {
            flags |= FreeTypeConstant.loadNoBitmap
        }
        return flags
    }

    /// Glyph `glyphs[0]` with each glyph after it drawn as a combining
    /// mark over it, its outline moved to
    /// ``UnshapedCluster/markOrigin(baseAdvance:markAdvance:)`` before it
    /// is rendered, as the builtin engine joins a mark's outline to its
    /// base's. A face of bitmap strikes has no outline to move, and draws
    /// no marks.
    func draw(_ glyphs: [UInt32], synthesis: Synthesis) -> GlyphBitmap? {
        guard let base = glyphs.first, glyphs.count == 1 || drawsMarks,
              var drawn = draw(base, synthesis: synthesis) else { return nil }
        guard glyphs.count > 1 else { return drawn }
        guard let baseAdvance = unscaledAdvance(base) else { return nil }
        for mark in glyphs.dropFirst() {
            guard let markAdvance = unscaledAdvance(mark) else { return nil }
            let origin = UnshapedCluster.markOrigin(baseAdvance: baseAdvance, markAdvance: markAdvance)
            let shift = IntegerMath.roundedDivide(origin * pixelsPerEm * FreeTypeConstant.subpixelsPerPixel, unitsPerEm)
            guard let ink = draw(mark, synthesis: synthesis, shift: shift) else { return nil }
            drawn = drawn.overlaid(by: ink)
        }
        return drawn
    }

    /// Glyph `index` at the face's size, `synthesis` applied the builtin
    /// engine's way: a shear of its slant, and each side of every stroke
    /// moved out by its emboldening; then moved right by `shift`, in 26.6.
    func draw(_ index: UInt32, synthesis: Synthesis, shift: Int = 0) -> GlyphBitmap? {
        let functions = library.functions
        if synthesis.contains(.italic), isScalable {
            let slant = (SyntheticStyle.slantNumerator * FreeTypeConstant.fixedOne + SyntheticStyle.slantDenominator / 2)
                / SyntheticStyle.slantDenominator
            // FT_Matrix: xx, xy, yx, yy; x' = xx·x + xy·y.
            var matrix: [CLong] = [FreeTypeConstant.fixedOne, slant, 0, FreeTypeConstant.fixedOne]
            matrix.withUnsafeMutableBytes { functions.setTransform(face, $0.baseAddress, nil) }
        } else {
            functions.setTransform(face, nil, nil)
        }
        guard functions.loadGlyph(face, index, loadFlags) == 0, let slot else { return nil }
        if slotField(slot, FreeTypeABI.glyphSlot.offset(of: "format"), as: UInt32.self) == FreeTypeConstant.formatOutline {
            let outline = slot + FreeTypeABI.glyphSlot.offset(of: "outline")
            if synthesis.contains(.bold) {
                // The strength is how much wider the outline grows: two of
                // the builtin engine's per-side offsets, in 26.6.
                let strength = 2 * pixelsPerEm * FreeTypeConstant.subpixelsPerPixel / SyntheticStyle.emboldenDivisor
                _ = functions.outlineEmboldenXY(outline, strength, strength)
                // EmboldenXY moves every point up and right by half the
                // strength as well, keeping the ink's lower left where it
                // was (ftoutln.c); the builtin engine grows it evenly.
                functions.outlineTranslate(outline, -strength / 2, -strength / 2)
            }
            if shift != 0 { functions.outlineTranslate(outline, shift, 0) }
            guard functions.renderGlyph(slot, FreeTypeConstant.renderNormal) == 0 else { return nil }
        }
        guard var glyph = bitmap(in: slot) else { return nil }
        if let strike = strikePixelsPerEm { glyph = glyph.scaled(by: pixelsPerEm, over: strike) }
        return glyph.croppedToInk()
    }

    /// The slot's rendered bitmap as a glyph on the pen.
    private func bitmap(in slot: UnsafeMutableRawPointer) -> GlyphBitmap? {
        let rows = Int(bitmapField(slot, "rows", as: UInt32.self))
        let width = Int(bitmapField(slot, "width", as: UInt32.self))
        let pitch = Int(bitmapField(slot, "pitch", as: Int32.self))
        let mode = bitmapField(slot, "pixel_mode", as: UInt8.self)
        let left = Int(slotField(slot, FreeTypeABI.glyphSlot.offset(of: "bitmap_left"), as: Int32.self))
        let top = Int(slotField(slot, FreeTypeABI.glyphSlot.offset(of: "bitmap_top"), as: Int32.self))
        let advanceX = slotField(slot, FreeTypeABI.glyphSlot.offset(of: "advance"), as: CLong.self)
        let advance = (advanceX + FreeTypeConstant.subpixelsPerPixel / 2) / FreeTypeConstant.subpixelsPerPixel
        guard rows > 0, width > 0, let buffer = bitmapField(slot, "buffer", as: UnsafePointer<UInt8>?.self) else {
            return GlyphBitmap(width: 0, height: 0, left: 0, top: 0, advance: advance, pixels: .coverage([]))
        }
        // A positive pitch puts the top row first in memory; a negative
        // one, the bottom row (FT_Bitmap).
        func row(_ y: Int) -> UnsafePointer<UInt8> { buffer + (pitch >= 0 ? y * pitch : (rows - 1 - y) * -pitch) }
        let pixels: GlyphPixels
        switch mode {
        case FreeTypeConstant.pixelModeGray:
            var coverage = [UInt8](repeating: 0, count: width * rows)
            for y in 0..<rows {
                let source = row(y)
                for x in 0..<width { coverage[y * width + x] = source[x] }
            }
            pixels = .coverage(coverage)
        case FreeTypeConstant.pixelModeMono:
            var coverage = [UInt8](repeating: 0, count: width * rows)
            for y in 0..<rows {
                let source = row(y)
                for x in 0..<width where source[x / 8] & (0x80 >> UInt8(x % 8)) != 0 { coverage[y * width + x] = .max }
            }
            pixels = .coverage(coverage)
        case FreeTypeConstant.pixelModeBGRA:
            var colours = [UInt8](repeating: 0, count: width * rows * PixelCanvas.bytesPerPixel)
            for y in 0..<rows {
                let source = row(y)
                for x in 0..<width {
                    let (from, to) = (x * 4, (y * width + x) * 4)
                    colours[to] = source[from + 2]
                    colours[to + 1] = source[from + 1]
                    colours[to + 2] = source[from]
                    colours[to + 3] = source[from + 3]
                }
            }
            pixels = .premultipliedRGBA(colours)
        default:
            return nil
        }
        return GlyphBitmap(width: width, height: rows, left: left, top: -top, advance: advance, pixels: pixels)
    }

    // MARK: - The ABI self-test

    /// Checks the mirrored struct prefixes against this face: the slot the
    /// face points to must point back at the face and the library, which a
    /// field read from the wrong place would not; and a glyph's advance
    /// and bitmap read through the mirror must agree with what FreeType's
    /// own functions say of it. Reading the slot's bitmap at a wrong
    /// offset gives sizes and a placement that contradict the metrics.
    func verifyABI() throws(SystemFontError) {
        func mismatch(_ what: String) -> SystemFontError {
            SystemFontError("FreeType \(library.version) does not lay out \(what) as the engine expects:"
                + " render with --font bundled")
        }
        guard let slot,
              slotField(slot, FreeTypeABI.glyphSlot.offset(of: "face"), as: OpaquePointer?.self) == face,
              slotField(slot, FreeTypeABI.glyphSlot.offset(of: "library"), as: OpaquePointer?.self) == library.handle
        else { throw mismatch("FT_FaceRec and FT_GlyphSlotRec") }
        guard faceCount > 0, glyphCount > 0, !isScalable || unitsPerEm > 0 else { throw mismatch("FT_FaceRec's counts") }
        let restoredSize = pixelsPerEm
        defer { if restoredSize > 0 { setSize(pixelsPerEm: restoredSize) } }
        let probes: [Unicode.Scalar] = ["0", "M", "a", "."]
        guard let index = probes.lazy.compactMap(glyphIndex).first else { return }
        let functions = library.functions
        let probeSize = 64
        if isScalable {
            guard functions.loadGlyph(face, index, FreeTypeConstant.loadNoScale | FreeTypeConstant.loadNoHinting
                                        | FreeTypeConstant.loadNoBitmap) == 0,
                  let unscaled = unscaledAdvance(index) else { throw mismatch("a glyph it loads") }
            let advanceX = slotField(slot, FreeTypeABI.glyphSlot.offset(of: "advance"), as: CLong.self)
            guard metric(slot, "horiAdvance") == unscaled, advanceX == unscaled else {
                throw mismatch("FT_Glyph_Metrics and the slot's advance")
            }
            // The advance at 64 px is unscaled · 64 / units per em, in 16.16:
            // a units per em read from the wrong place would scale it wrong.
            _ = functions.setPixelSizes(face, 0, UInt32(probeSize))
            var scaled: CLong = 0
            guard functions.getAdvance(face, index, FreeTypeConstant.loadNoHinting, &scaled) == 0 else {
                throw mismatch("a glyph's advance")
            }
            let expected = unscaled * probeSize * FreeTypeConstant.fixedOne / unitsPerEm
            guard abs(scaled - expected) <= FreeTypeConstant.fixedOne / FreeTypeConstant.subpixelsPerPixel else {
                throw mismatch("FT_FaceRec's units_per_EM")
            }
        } else {
            setSize(pixelsPerEm: probeSize)
        }
        guard functions.loadGlyph(face, index, loadFlags | FreeTypeConstant.loadRender) == 0 else {
            throw mismatch("a glyph it renders")
        }
        let rows = Int(bitmapField(slot, "rows", as: UInt32.self))
        let width = Int(bitmapField(slot, "width", as: UInt32.self))
        let pitch = Int(bitmapField(slot, "pitch", as: Int32.self))
        let mode = bitmapField(slot, "pixel_mode", as: UInt8.self)
        let grays = bitmapField(slot, "num_grays", as: UInt16.self)
        let buffer = bitmapField(slot, "buffer", as: UnsafePointer<UInt8>?.self)
        let left = Int(slotField(slot, FreeTypeABI.glyphSlot.offset(of: "bitmap_left"), as: Int32.self))
        let top = Int(slotField(slot, FreeTypeABI.glyphSlot.offset(of: "bitmap_top"), as: Int32.self))
        let one = FreeTypeConstant.subpixelsPerPixel
        func ceiling(_ value: Int) -> Int { (value + one - 1) >> 6 }
        let bytesPerPixel = switch mode {
        case FreeTypeConstant.pixelModeGray: grays == FreeTypeConstant.grayLevels ? 1 : 0
        case FreeTypeConstant.pixelModeBGRA: PixelCanvas.bytesPerPixel
        case FreeTypeConstant.pixelModeMono: 1
        default: 0
        }
        guard bytesPerPixel > 0, mode == FreeTypeConstant.pixelModeMono || abs(pitch) >= width * bytesPerPixel,
              abs(width - ceiling(metric(slot, "width"))) <= 2, abs(rows - ceiling(metric(slot, "height"))) <= 2,
              abs(left - (metric(slot, "horiBearingX") >> 6)) <= 1, abs(top - ceiling(metric(slot, "horiBearingY"))) <= 1,
              width * rows == 0 || buffer != nil
        else { throw mismatch("FT_Bitmap and the slot's bitmap placement") }
        if let buffer, width * rows > 0, pitch > 0, mode == FreeTypeConstant.pixelModeGray {
            let ink = (0..<rows).reduce(0) { sum, y in sum + (0..<width).reduce(0) { $0 + Int(buffer[y * pitch + $1]) } }
            guard ink > 0 else { throw mismatch("the rendered bitmap") }
        }
        library.isVerified = true
    }
}
#endif
