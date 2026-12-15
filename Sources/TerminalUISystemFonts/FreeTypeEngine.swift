#if canImport(Glibc)
import TerminalUIRaster

/// FreeType's glyphs: fontconfig's monospaced font, font files, or the
/// cascade, drawn unhinted with grayscale anti-aliasing. FreeType does no
/// shaping, so a cluster is drawn as ``UnshapedCluster`` spells it, as the
/// builtin engine draws it: a precomposed letter, else a base and its
/// marks; an emoji sequence is its first scalar's glyph.
final class FreeTypeEngine: SystemFontEngine {
    let name: String
    let cellAdvance: (units: Int, unitsPerEm: Int)?
    private let library: FreeTypeLibrary
    private let pixelsPerEm: Int
    private let source: Source
    /// The cascade's faces, opened as characters ask for them.
    private var cascadeFaces: [FontLocation: FreeTypeFace?] = [:]

    private enum Source {
        case family(regular: FreeTypeFace, bold: FreeTypeFace?, italic: FreeTypeFace?, boldItalic: FreeTypeFace?)
        case cascade(FontDiscovery)
    }

    init(_ font: SystemGlyphSource.Font, size: GlyphSize) throws(SystemFontError) {
        let library = try FreeTypeLibrary()
        let pixelsPerEm = size.pixelsPerEm * size.scale
        self.library = library
        self.pixelsPerEm = pixelsPerEm
        func open(_ path: String, index: Int = 0) throws(SystemFontError) -> FreeTypeFace {
            guard let face = try library.openFace(path: path, index: index) else {
                throw SystemFontError("\(path): FreeType \(library.version) reads no font in it")
            }
            face.setSize(pixelsPerEm: pixelsPerEm)
            return face
        }
        func openFile(_ path: String?) throws(SystemFontError) -> FreeTypeFace? {
            guard let path else { return nil }
            return try open(path)
        }
        func openFound(_ location: FontLocation?) throws(SystemFontError) -> FreeTypeFace? {
            guard let location else { return nil }
            return try open(location.path, index: location.index)
        }
        switch font {
        case .files(let files):
            source = .family(regular: try open(files.regular), bold: try openFile(files.bold),
                             italic: try openFile(files.italic), boldItalic: try openFile(files.boldItalic))
        case .system:
            let discovery = try FontDiscovery(library: library)
            guard let regular = try openFound(try discovery.systemFont(.regular)) else { throw Self.noFont(discovery) }
            source = .family(regular: regular, bold: try openFound(try discovery.systemFont(.bold)),
                             italic: try openFound(try discovery.systemFont(.italic)),
                             boldItalic: try openFound(try discovery.systemFont(.boldItalic)))
        case .cascade:
            let discovery = try FontDiscovery(library: library)
            // Opening the system's font checks the ABI before any glyph is
            // asked for, when an error can still be reported.
            guard try openFound(try discovery.systemFont(.regular)) != nil else { throw Self.noFont(discovery) }
            source = .cascade(discovery)
        }
        switch source {
        case .family(let regular, _, _, _):
            name = regular.familyName
            cellAdvance = regular.glyphIndex("0").flatMap(regular.unscaledAdvance).map { ($0, regular.unitsPerEm) }
        case .cascade:
            name = "the system font cascade"
            cellAdvance = nil
        }
    }

    func glyph(_ character: Character, style: FontStyle) -> GlyphBitmap? {
        let spellings = UnshapedCluster.spellings(of: character)
        switch source {
        case .family(let regular, let bold, let italic, let boldItalic):
            for (face, synthesis) in style.faces(regular: regular, bold: bold, italic: italic, boldItalic: boldItalic) {
                guard let glyphs = face.glyphs(for: spellings) else { continue }
                return face.draw(glyphs, synthesis: synthesis)
            }
            return nil
        case .cascade(let discovery):
            for location in discovery.fonts(covering: character) {
                guard let face = cascadeFace(location), let glyphs = face.glyphs(for: spellings) else { continue }
                // A colour face is drawn as itself; there is no bold emoji.
                return face.draw(glyphs, synthesis: face.hasColour ? [] : Synthesis(style))
            }
            return nil
        }
    }

    private func cascadeFace(_ location: FontLocation) -> FreeTypeFace? {
        if let known = cascadeFaces[location] { return known }
        let face = (try? library.openFace(path: location.path, index: location.index)) ?? nil
        face?.setSize(pixelsPerEm: pixelsPerEm)
        cascadeFaces[location] = face
        return face
    }

    private static func noFont(_ discovery: FontDiscovery) -> SystemFontError {
        let looked = discovery.usesFontconfig ? "fontconfig matches no font"
            : "no font under \(discovery.directories.joined(separator: ", ")), and fontconfig is not installed"
        return SystemFontError("this system has no font to draw with (\(looked)): install one, such as"
            + " fonts-dejavu-core, or render with --font bundled")
    }
}

extension FreeTypeFace {
    /// The glyphs of the first of `spellings` this face can draw whole:
    /// every scalar mapped, and marks only on a face whose outlines move.
    func glyphs(for spellings: [[Unicode.Scalar]]) -> [UInt32]? {
        for spelling in spellings where spelling.count == 1 || drawsMarks {
            let glyphs = spelling.compactMap(glyphIndex)
            if !glyphs.isEmpty, glyphs.count == spelling.count { return glyphs }
        }
        return nil
    }
}
#endif
