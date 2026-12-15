/// A C struct's field offsets, computed as the C compilers of the systems
/// FreeType is loaded on lay them out: each field at the next multiple of
/// its alignment, a nested struct aligned to its widest member and its size
/// rounded up to that (System V x86-64 psABI §3.1.2, and AAPCS64 §5.7 for
/// AArch64, which agree for these types). `long` and pointers take the
/// platform's width: Swift's `CLong` and `UnsafeRawPointer`.
///
/// Swift does not promise to lay its own structs out as C does, so the
/// mirrored structs are read through raw pointers at these offsets.
struct CStructLayout: Sendable {
    indirect enum Field: Sendable {
        case int8
        case int16
        case int32
        case long
        case pointer
        case structure(CStructLayout)

        var size: Int {
            switch self {
            case .int8: 1
            case .int16: 2
            case .int32: 4
            case .long: MemoryLayout<CLong>.size
            case .pointer: MemoryLayout<UnsafeRawPointer>.size
            case .structure(let layout): layout.size
            }
        }

        var alignment: Int {
            switch self {
            case .structure(let layout): layout.alignment
            default: size
            }
        }
    }

    private let offsets: [String: Int]
    let size: Int
    let alignment: Int

    init(_ fields: [(name: String, field: Field)]) {
        var offsets: [String: Int] = [:]
        var position = 0
        var alignment = 1
        for (name, field) in fields {
            position = Self.aligned(position, to: field.alignment)
            offsets[name] = position
            position += field.size
            alignment = max(alignment, field.alignment)
        }
        self.offsets = offsets
        self.alignment = alignment
        size = Self.aligned(position, to: alignment)
    }

    func offset(of name: String) -> Int {
        guard let offset = offsets[name] else { preconditionFailure("the mirrored struct has no field \(name)") }
        return offset
    }

    private static func aligned(_ position: Int, to alignment: Int) -> Int {
        (position + alignment - 1) / alignment * alignment
    }
}

/// The public prefixes of FreeType's structs that the Linux engine reads,
/// mirrored from `freetype.h` and `ftimage.h` of soname 6 (FreeType 2.x).
/// Only fields public and in place since FreeType 2.0 are named; a struct
/// is mirrored only up to the last field read, so what FreeType appends
/// later moves nothing here. `FreeTypeFace.verifyABI()` checks the mirror
/// against the loaded library before any glyph is drawn.
enum FreeTypeABI {
    /// `FT_Generic`: a pointer and a finalizer.
    static let generic = CStructLayout([("data", .pointer), ("finalizer", .pointer)])
    /// `FT_BBox`: four `FT_Pos`, which are `long`.
    static let boundingBox = CStructLayout([("xMin", .long), ("yMin", .long), ("xMax", .long), ("yMax", .long)])
    /// `FT_Vector`.
    static let vector = CStructLayout([("x", .long), ("y", .long)])

    /// `FT_FaceRec`, up to `glyph`, the slot glyphs load into.
    static let face = CStructLayout([
        ("num_faces", .long), ("face_index", .long), ("face_flags", .long), ("style_flags", .long),
        ("num_glyphs", .long), ("family_name", .pointer), ("style_name", .pointer),
        ("num_fixed_sizes", .int32), ("available_sizes", .pointer), ("num_charmaps", .int32), ("charmaps", .pointer),
        ("generic", .structure(generic)), ("bbox", .structure(boundingBox)),
        ("units_per_EM", .int16), ("ascender", .int16), ("descender", .int16), ("height", .int16),
        ("max_advance_width", .int16), ("max_advance_height", .int16),
        ("underline_position", .int16), ("underline_thickness", .int16),
        ("glyph", .pointer),
    ])

    /// `FT_Bitmap_Size`: one strike of a bitmap font.
    static let bitmapSize = CStructLayout([
        ("height", .int16), ("width", .int16), ("size", .long), ("x_ppem", .long), ("y_ppem", .long),
    ])

    /// `FT_Glyph_Metrics`, in 26.6 pixels (font units under
    /// `FT_LOAD_NO_SCALE`).
    static let glyphMetrics = CStructLayout([
        ("width", .long), ("height", .long), ("horiBearingX", .long), ("horiBearingY", .long),
        ("horiAdvance", .long), ("vertBearingX", .long), ("vertBearingY", .long), ("vertAdvance", .long),
    ])

    /// `FT_Bitmap`.
    static let bitmap = CStructLayout([
        ("rows", .int32), ("width", .int32), ("pitch", .int32), ("buffer", .pointer),
        ("num_grays", .int16), ("pixel_mode", .int8), ("palette_mode", .int8), ("palette", .pointer),
    ])

    /// `FT_Outline`'s fields, only so the slot's `outline` lands right:
    /// `FT_Outline_EmboldenXY` is handed its address.
    static let outline = CStructLayout([
        ("n_contours", .int16), ("n_points", .int16), ("points", .pointer), ("tags", .pointer),
        ("contours", .pointer), ("flags", .int32),
    ])

    /// `FT_GlyphSlotRec`, up to `outline`. `glyph_index` was `reserved`
    /// before 2.10: the same `FT_UInt` in the same place.
    static let glyphSlot = CStructLayout([
        ("library", .pointer), ("face", .pointer), ("next", .pointer), ("glyph_index", .int32),
        ("generic", .structure(generic)), ("metrics", .structure(glyphMetrics)),
        ("linearHoriAdvance", .long), ("linearVertAdvance", .long), ("advance", .structure(vector)),
        ("format", .int32), ("bitmap", .structure(bitmap)), ("bitmap_left", .int32), ("bitmap_top", .int32),
        ("outline", .structure(outline)),
    ])
}
