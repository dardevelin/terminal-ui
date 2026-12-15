import Foundation
import TerminalUIConfig
import TerminalUIRaster
import TerminalUIRecording
import TerminalUISystemFonts

// The raster side of `swtui record render`: the fonts a PNG or GIF draws
// its text with, and the `[render]` section of `.terminalui/terminalui.toml`
// that every format's settings may come from.

// MARK: - [render]

/// `[render]` in `.terminalui/terminalui.toml`: the render flags' defaults
/// for this project, spelled as the flags are less their dashes, with `_`
/// for `-` (`font_size = 15`, `missing_glyph = "fail"`), and
/// `fallback_fonts = ["a.ttf", "b.ttf"]` for `--fallback-font`. A flag on
/// the command line wins. swtui reads it itself: it is no part of
/// `DiagConfig`, which configures a running app.
///
/// The settings parser reads strings, integers, booleans and lists of
/// strings, so a decimal or a duration is a string: `line_height = "1.2"`,
/// `quantum = "40ms"`.
enum RenderSection {
    static let name = "render"
    static let fallbackFontsKey = "fallback_fonts"

    /// The keys `[render]` takes: each one's flag.
    static let flags: [String: String] = Dictionary(uniqueKeysWithValues: [
        "palette", "font-size", "line-height", "padding", "scale", "quantum", "clock", "loop-pause",
        "font", "font-bold", "font-italic", "font-bold-italic", "engine", "missing-glyph", "png-colours",
    ].map { ($0.replacingOccurrences(of: "-", with: "_"), "--" + $0) })

    /// The section's settings as flags and their values, and its fallback
    /// fonts; nil values when the file has no `[render]`. A key it does not
    /// know, or a value it cannot read, is an error naming its line.
    static func load(from path: String = DiagPaths.configFile) throws(RenderSettingsError)
        -> (options: [String: String], fallbackFonts: [String]) {
        guard let contents = try? String(contentsOfFile: path, encoding: .utf8) else { return ([:], []) }
        let document = TOMLParser.document(contents)
        let renderLines = lines(inSection: name, of: contents)
        if let problem = document.problems.first(where: { renderLines.contains($0.line) }) {
            throw RenderSettingsError("\(path): [\(name)] \(problem)")
        }
        var options: [String: String] = [:]
        var fallbackFonts: [String] = []
        for entry in document.entries where entry.section == name {
            let place = "\(path) line \(entry.line)"
            if entry.key == fallbackFontsKey {
                guard case .strings(let paths) = entry.value else {
                    throw RenderSettingsError("\(place): \(fallbackFontsKey) is a list of font paths, as [\"a.ttf\"]")
                }
                fallbackFonts = paths
                continue
            }
            guard let flag = flags[entry.key] else {
                throw RenderSettingsError("\(place): [\(name)] has no key \(entry.key); it takes "
                    + (flags.keys.sorted() + [fallbackFontsKey]).joined(separator: ", "))
            }
            switch entry.value {
            case .string(let text): options[flag] = text
            case .integer(let number): options[flag] = String(number)
            case .bool, .strings:
                throw RenderSettingsError("\(place): \(entry.key) takes a string or a number")
            }
        }
        return (options, fallbackFonts)
    }

    /// The 1-based numbers of the lines inside `[section]`, its header
    /// excluded: where a problem the parser reports belongs to it.
    private static func lines(inSection section: String, of contents: String) -> Set<Int> {
        var inside = false
        var numbers: Set<Int> = []
        for (index, line) in contents.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("[") {
                inside = trimmed.replacingOccurrences(of: " ", with: "").hasPrefix("[\(section)]")
                continue
            }
            if inside { numbers.insert(index + 1) }
        }
        return numbers
    }
}

struct RenderSettingsError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

// MARK: - Fonts

/// JetBrains Mono, bundled under `tools/fonts/JetBrainsMono/` in the
/// checkout swtui was built from, found from this source file's own path:
/// the font is developer tooling, in no product, so an installed swtui has
/// no copy of its own. `--font bundled` draws raster pictures with it, and
/// `--svg-embed-font` carries it.
enum BundledFont {
    static let family = "JetBrains Mono"
    static let directory = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("tools/fonts/JetBrainsMono")

    static let files: [FontStyle: String] = [
        .regular: "JetBrainsMono-Regular.ttf", .bold: "JetBrainsMono-Bold.ttf",
        .italic: "JetBrainsMono-Italic.ttf", .boldItalic: "JetBrainsMono-BoldItalic.ttf",
    ]

    static func path(_ style: FontStyle) -> String {
        directory.appendingPathComponent(files[style] ?? "").path
    }
}

/// The fonts a raster picture's text is drawn with, from `--font`,
/// `--font-bold`, `--font-italic`, `--font-bold-italic`, `--fallback-font`,
/// `--engine` and `--missing-glyph`.
///
/// `--font system` (the default) is the system's monospaced font, drawn by
/// the system engine (``SystemGlyphSource``: CoreText on macOS, FreeType on
/// Linux); `--font bundled` is ``BundledFont``, the docs' reproducible
/// choice; `--font PATH` is a font file (face 0 of a collection), a style
/// without a file of its own synthesized from the nearest one.
///
/// `--engine auto` draws `system`, and a family or fallback with a CFF
/// (OTF) file, with the system engine, and `bundled` and TrueType files
/// with the builtin one, whose pixels are the same bytes on every system.
/// `builtin` and `system` choose one engine for every font named.
///
/// After the fonts named comes the system's font cascade — every font
/// installed — with `--font system`, and else only under `--missing-glyph
/// system`. When `--font` is not `system` and the cascade cannot load
/// (no FreeType on Linux), the picture is drawn without it and the
/// missing-glyph warning says why.
struct RasterFonts {
    enum Engine: String, CaseIterable {
        case auto
        case builtin
        case system
    }

    static let defaultFont = "system"
    /// The size the fonts are opened at to check them, before the
    /// picture's size is known: any size does.
    private static let probeSize = GlyphSize(pixelsPerEm: 15)
    private static let styleFlags: [(flag: String, style: FontStyle)] = [
        ("--font-bold", .bold), ("--font-italic", .italic), ("--font-bold-italic", .boldItalic),
    ]

    /// A family of fonts and the engine that draws it.
    private enum Family {
        case builtin(FontSet)
        case system(SystemGlyphSource.Font)
    }

    private let family: Family
    private let fallbacks: [Family]
    private let usesCascade: Bool
    /// Why the system's cascade could not be asked, when the missing-glyph
    /// policy would have asked it.
    let cascadeUnavailable: String?
    /// The cell's width as a share of the font's size: a monospaced font's
    /// advance over its em, read from the digit zero, which every such font
    /// has at its one advance.
    let advance: Proportion

    init(options: [String: String], fallbackFonts: [String], missingGlyph: MissingGlyphPolicy) throws(RenderSettingsError) {
        let engineName = options["--engine"] ?? Engine.auto.rawValue
        guard let engine = Engine(rawValue: engineName) else {
            throw RenderSettingsError("--engine is \(Engine.allCases.map(\.rawValue).joined(separator: ", ")),"
                + " not \(engineName)")
        }
        let font = options["--font"] ?? Self.defaultFont
        var files: [FontStyle: String] = [:]
        for (flag, style) in Self.styleFlags {
            if let path = options[flag] { files[style] = path }
        }
        switch font {
        case "system":
            guard engine != .builtin else {
                throw RenderSettingsError("--font system is drawn by the system engine, and --engine builtin draws only"
                    + " font files: give --font bundled or --font PATH, or --engine auto")
            }
            if let flag = Self.styleFlags.first(where: { options[$0.flag] != nil })?.flag {
                throw RenderSettingsError("\(flag) names a file of a font file's family; --font system takes its styles"
                    + " from the system's font: give --font bundled or --font PATH with it")
            }
            family = .system(.system)
        case "bundled":
            guard FileManager.default.fileExists(atPath: BundledFont.directory.path) else {
                throw RenderSettingsError("the bundled font is not at \(BundledFont.directory.path), where the checkout"
                    + " swtui was built from keeps it: give a font file with --font PATH")
            }
            for style in FontStyle.allCases where files[style] == nil { files[style] = BundledFont.path(style) }
            family = try Self.family(files, engine: engine)
        case let path:
            files[.regular] = path
            family = try Self.family(files, engine: engine)
        }
        var fallbacks: [Family] = []
        for path in fallbackFonts { fallbacks.append(try Self.family([.regular: path], engine: engine)) }
        self.fallbacks = fallbacks

        switch family {
        case .builtin(let fonts):
            advance = Self.advance(of: fonts.regular)
        case .system(let font):
            let probe = try Self.open(font, size: Self.probeSize)
            advance = probe.cellAdvance.map { Proportion($0.units, $0.unitsPerEm) } ?? CellMetrics.jetBrainsMonoAdvance
        }
        var usesCascade = font == "system" || missingGlyph == .system
        var cascadeUnavailable: String?
        if usesCascade {
            do throws(RenderSettingsError) {
                _ = try Self.open(.cascade, size: Self.probeSize)
            } catch {
                guard font != "system" else { throw error }
                (usesCascade, cascadeUnavailable) = (false, error.description)
            }
        }
        self.usesCascade = usesCascade
        self.cascadeUnavailable = cascadeUnavailable
    }

    /// The glyph sources, best first, at the picture's size.
    func sources(fontSize: Int, scale: Int) throws(RenderSettingsError) -> [any GlyphSource] {
        let size = GlyphSize(pixelsPerEm: fontSize, scale: scale)
        var sources: [any GlyphSource] = []
        for family in [family] + fallbacks {
            switch family {
            case .builtin(let fonts): sources.append(BuiltinGlyphSource(fonts: fonts, size: size))
            case .system(let font): sources.append(try Self.open(font, size: size))
            }
        }
        if usesCascade { sources.append(try Self.open(.cascade, size: size)) }
        return sources
    }

    /// The family `files` make, drawn by `engine`; under `auto`, by the
    /// system engine when a file has CFF outlines, which the builtin engine
    /// does not draw.
    private static func family(_ files: [FontStyle: String], engine: Engine) throws(RenderSettingsError) -> Family {
        guard let regularPath = files[.regular] else { preconditionFailure("every font choice names a regular face") }
        let systemFiles = SystemFontFiles(regular: regularPath, bold: files[.bold], italic: files[.italic],
                                          boldItalic: files[.boldItalic])
        if engine == .system {
            _ = try open(.files(systemFiles), size: probeSize)
            return .system(.files(systemFiles))
        }
        var parsed: [FontStyle: TrueTypeFont] = [:]
        for (style, path) in files {
            guard let data = FileManager.default.contents(atPath: path) else {
                throw RenderSettingsError("cannot read the font \(path)")
            }
            do {
                parsed[style] = try TrueTypeFont(bytes: [UInt8](data))
            } catch .cffOutlines where engine == .auto {
                _ = try open(.files(systemFiles), size: probeSize)
                return .system(.files(systemFiles))
            } catch .cffOutlines {
                throw RenderSettingsError("\(path): the font has CFF outlines (an OTF font), which --engine builtin does"
                    + " not draw: render it with --engine auto or system")
            } catch {
                throw RenderSettingsError("\(path): \(error)")
            }
        }
        guard let regular = parsed[.regular] else { preconditionFailure("the regular face was read") }
        return .builtin(FontSet(regular: regular, bold: parsed[.bold], italic: parsed[.italic],
                                boldItalic: parsed[.boldItalic]))
    }

    private static func open(_ font: SystemGlyphSource.Font, size: GlyphSize) throws(RenderSettingsError)
        -> SystemGlyphSource {
        do {
            return try SystemGlyphSource(font, size: size)
        } catch {
            throw RenderSettingsError(error.description)
        }
    }

    private static func advance(of font: TrueTypeFont) -> Proportion {
        guard let glyph = font.glyphID(for: "0"), let width = try? font.advanceWidth(ofGlyph: glyph),
              width > 0 else { return CellMetrics.jetBrainsMonoAdvance }
        return Proportion(width, font.unitsPerEm)
    }
}

// MARK: - Missing glyphs

extension MissingGlyphPolicy {
    /// `--missing-glyph`, `system` when it is not given.
    init(option: String?) throws(RenderSettingsError) {
        guard let policy = MissingGlyphPolicy(rawValue: option ?? MissingGlyphPolicy.system.rawValue) else {
            throw RenderSettingsError("--missing-glyph is \(MissingGlyphPolicy.allCases.map(\.rawValue).joined(separator: ", ")),"
                + " not \(option ?? "")")
        }
        self = policy
    }
}
