#if canImport(Glibc)
import Foundation
import Glibc
import TerminalUIRaster

/// Where a face is: a file, and the face's index in it.
struct FontLocation: Hashable {
    let path: String
    let index: Int
}

/// The fontconfig entry points discovery calls, bound with `dlsym` from
/// `libfontconfig.so.1`. No struct of fontconfig's is read: patterns are
/// opaque, and values come out through `FcPatternGet*`.
struct FontconfigFunctions {
    let initLoadConfigAndFonts: @convention(c) () -> OpaquePointer?
    let configDestroy: @convention(c) (OpaquePointer) -> Void
    let nameParse: @convention(c) (UnsafePointer<UInt8>) -> OpaquePointer?
    let patternDestroy: @convention(c) (OpaquePointer) -> Void
    let patternAddCharSet: @convention(c) (OpaquePointer, UnsafePointer<CChar>, OpaquePointer) -> Int32
    let charSetCreate: @convention(c) () -> OpaquePointer?
    let charSetAddChar: @convention(c) (OpaquePointer, UInt32) -> Int32
    let charSetDestroy: @convention(c) (OpaquePointer) -> Void
    let configSubstitute: @convention(c) (OpaquePointer?, OpaquePointer, Int32) -> Int32
    let defaultSubstitute: @convention(c) (OpaquePointer) -> Void
    let fontMatch: @convention(c) (OpaquePointer?, OpaquePointer, UnsafeMutablePointer<Int32>) -> OpaquePointer?
    let patternGetString: @convention(c) (OpaquePointer, UnsafePointer<CChar>, Int32,
                                          UnsafeMutablePointer<UnsafeMutablePointer<UInt8>?>) -> Int32
    let patternGetInteger: @convention(c) (OpaquePointer, UnsafePointer<CChar>, Int32, UnsafeMutablePointer<Int32>) -> Int32

    init(_ library: SharedLibrary) throws(SystemFontError) {
        initLoadConfigAndFonts = try library.function("FcInitLoadConfigAndFonts", as: type(of: initLoadConfigAndFonts))
        configDestroy = try library.function("FcConfigDestroy", as: type(of: configDestroy))
        nameParse = try library.function("FcNameParse", as: type(of: nameParse))
        patternDestroy = try library.function("FcPatternDestroy", as: type(of: patternDestroy))
        patternAddCharSet = try library.function("FcPatternAddCharSet", as: type(of: patternAddCharSet))
        charSetCreate = try library.function("FcCharSetCreate", as: type(of: charSetCreate))
        charSetAddChar = try library.function("FcCharSetAddChar", as: type(of: charSetAddChar))
        charSetDestroy = try library.function("FcCharSetDestroy", as: type(of: charSetDestroy))
        configSubstitute = try library.function("FcConfigSubstitute", as: type(of: configSubstitute))
        defaultSubstitute = try library.function("FcDefaultSubstitute", as: type(of: defaultSubstitute))
        fontMatch = try library.function("FcFontMatch", as: type(of: fontMatch))
        patternGetString = try library.function("FcPatternGetString", as: type(of: patternGetString))
        patternGetInteger = try library.function("FcPatternGetInteger", as: type(of: patternGetInteger))
    }
}

/// fontconfig, loaded with `dlopen`: what a Linux desktop's terminal asks
/// for its font, so `monospace` here is the font the person's terminal
/// most likely draws in.
final class Fontconfig {
    static let soname = "libfontconfig.so.1"

    /// `fontconfig.h`'s names and values.
    private enum Name {
        static let file = "file"
        static let index = "index"
        static let charset = "charset"
        /// `FcMatchPattern`, `FcResultMatch`.
        static let matchPattern: Int32 = 0
        static let resultMatch: Int32 = 0
        /// `FC_WEIGHT_BOLD`, `FC_SLANT_ITALIC`.
        static let bold = "weight=200"
        static let italic = "slant=100"
        static let monospace = "monospace"
    }

    private let shared: SharedLibrary
    private let functions: FontconfigFunctions
    private let config: OpaquePointer

    /// Nil when the library is absent or has no configuration to load.
    init?(soname: String = Fontconfig.soname) {
        guard let shared = SharedLibrary(soname), let functions = try? FontconfigFunctions(shared),
              let config = functions.initLoadConfigAndFonts() else { return nil }
        self.shared = shared
        self.functions = functions
        self.config = config
    }

    deinit { functions.configDestroy(config) }

    /// The face fontconfig picks for monospaced text of `style`, given
    /// that it must have `character` if one is named.
    func match(_ style: FontStyle, covering character: Unicode.Scalar? = nil) -> FontLocation? {
        var name = Name.monospace
        if style.isBold { name += ":" + Name.bold }
        if style.isItalic { name += ":" + Name.italic }
        let parsed = name.withCString { text in
            text.withMemoryRebound(to: UInt8.self, capacity: name.utf8.count + 1) { functions.nameParse($0) }
        }
        guard let pattern = parsed else { return nil }
        defer { functions.patternDestroy(pattern) }
        if let character, let set = functions.charSetCreate() {
            _ = functions.charSetAddChar(set, character.value)
            // The pattern keeps a reference of its own.
            _ = functions.patternAddCharSet(pattern, Name.charset, set)
            functions.charSetDestroy(set)
        }
        _ = functions.configSubstitute(config, pattern, Name.matchPattern)
        functions.defaultSubstitute(pattern)
        var result: Int32 = 0
        guard let matched = functions.fontMatch(config, pattern, &result) else { return nil }
        defer { functions.patternDestroy(matched) }
        var file: UnsafeMutablePointer<UInt8>?
        guard result == Name.resultMatch, functions.patternGetString(matched, Name.file, 0, &file) == Name.resultMatch,
              let file else { return nil }
        var index: Int32 = 0
        _ = functions.patternGetInteger(matched, Name.index, 0, &index)
        return FontLocation(path: String(cString: file), index: Int(index))
    }
}

/// How the Linux engine finds fonts: fontconfig when it loads, else a scan
/// of the standard font directories (a minimal image may have fonts and
/// FreeType but no fontconfig).
final class FontDiscovery {
    /// Where fonts are installed, system-wide and for the user (the XDG
    /// data directories' `fonts`, and the older `~/.fonts`).
    static var standardDirectories: [String] {
        let home = ProcessInfo.processInfo.environment["HOME"] ?? ""
        return ["/usr/share/fonts", "/usr/local/share/fonts"]
            + (home.isEmpty ? [] : [home + "/.local/share/fonts", home + "/.fonts"])
    }

    /// Monospaced families a scan prefers, in order: those Linux
    /// distributions install by default, then common programmers' fonts.
    static let preferredFamilies = [
        "DejaVu Sans Mono", "Liberation Mono", "Noto Sans Mono", "Ubuntu Mono", "Cascadia Mono", "Source Code Pro",
        "Fira Mono", "Hack", "JetBrains Mono", "Inconsolata",
    ]

    private static let fontExtensions: Set = ["ttf", "otf", "ttc", "otc"]

    let library: FreeTypeLibrary
    let directories: [String]
    private let fontconfig: Fontconfig?
    /// Every face the scan found, regular faces first, each group in path
    /// order. Empty with fontconfig.
    private let scanned: [FreeTypeFace]

    var usesFontconfig: Bool { fontconfig != nil }

    /// Throws only when a face fails the ABI self-test; a file FreeType
    /// cannot read is passed over.
    init(library: FreeTypeLibrary, fontconfigSoname: String = Fontconfig.soname,
         directories: [String] = FontDiscovery.standardDirectories) throws(SystemFontError) {
        self.library = library
        self.directories = directories
        fontconfig = Fontconfig(soname: fontconfigSoname)
        guard fontconfig == nil else {
            scanned = []
            return
        }
        var faces: [FreeTypeFace] = []
        for path in Self.fontFiles(in: directories) {
            guard let first = try library.openFace(path: path) else { continue }
            faces.append(first)
            for index in 1..<max(1, first.faceCount) {
                if let face = try library.openFace(path: path, index: index) { faces.append(face) }
            }
        }
        scanned = faces.filter { !$0.isBold && !$0.isItalic } + faces.filter { $0.isBold || $0.isItalic }
    }

    /// The system's monospaced face for `style`; nil when there is none,
    /// or, for a style other than regular, when the family has no such face
    /// and the engine should synthesize it from regular.
    func systemFont(_ style: FontStyle) throws(SystemFontError) -> FontLocation? {
        if let fontconfig {
            guard let location = fontconfig.match(style) else { return nil }
            guard style != .regular else { return location }
            // fontconfig answers with the nearest face, which for a family
            // without bold is regular: that is no bold face.
            guard let regular = fontconfig.match(.regular), regular != location,
                  let face = try library.openFace(path: location.path, index: location.index),
                  let regularFace = try library.openFace(path: regular.path, index: regular.index),
                  face.familyName == regularFace.familyName,
                  face.isBold == style.isBold, face.isItalic == style.isItalic else { return nil }
            return location
        }
        let monospaced = scanned.filter { $0.isFixedWidth && $0.isScalable }
        let families = monospaced.filter { !$0.isBold && !$0.isItalic }.map(\.familyName)
        guard let family = Self.preferredFamilies.first(where: families.contains) ?? families.first,
              let face = monospaced.first(where: {
                  $0.familyName == family && $0.isBold == style.isBold && $0.isItalic == style.isItalic
              }) else { return nil }
        return location(of: face)
    }

    /// Faces that have `character`, best first.
    func fonts(covering character: Character) -> [FontLocation] {
        guard let scalar = character.unicodeScalars.first else { return [] }
        if let fontconfig {
            return fontconfig.match(.regular, covering: scalar).map { [$0] } ?? []
        }
        return scanned.filter { $0.glyphIndex(scalar) != nil }.map(location)
    }

    private func location(of face: FreeTypeFace) -> FontLocation {
        FontLocation(path: face.path, index: face.index)
    }

    private static func fontFiles(in directories: [String]) -> [String] {
        var files: [String] = []
        for directory in directories {
            guard let walker = FileManager.default.enumerator(atPath: directory) else { continue }
            for case let relative as String in walker
            where fontExtensions.contains((relative as NSString).pathExtension.lowercased()) {
                files.append(directory + "/" + relative)
            }
        }
        return files.sorted()
    }
}
#endif
