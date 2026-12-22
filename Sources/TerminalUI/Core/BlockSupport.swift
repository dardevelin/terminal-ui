/// Which terminals draw sextants and octants themselves, and since when.
///
/// A terminal that leaves them to a font shows a box or a gap where the font
/// has none, so only one known to draw them is given them. Each version here
/// is the first whose own source draws every character the mosaic uses.
enum BlockSupport {
    static let override = "TERMINALUI_BLOCKS"

    /// The first version to draw each mosaic; nil where none has.
    private struct Since {
        var sextants: [Int]?
        var octants: [Int]?

        func finest(at version: [Int]) -> BlockMosaic {
            func reached(_ first: [Int]?) -> Bool {
                first.map { !version.lexicographicallyPrecedes($0) } ?? false
            }
            return reached(octants) ? .octants : reached(sextants) ? .sextants : .halves
        }
    }

    /// By `TERM_PROGRAM`. WezTerm's versions begin with their date; the
    /// octants came after its last release, 20240203. Rio draws the octants
    /// but not the upper quarter block (U+1FB82) among them.
    private static let programs: [String: Since] = [
        "ghostty": Since(sextants: [0], octants: [1, 1, 1]),
        "WezTerm": Since(sextants: [20_210_814], octants: [20_250_208]),
        "rio": Since(sextants: [0, 2, 13], octants: nil),
    ]

    /// By `VTE_VERSION`, GNOME Terminal's and its kin's: 0.78.0 is 7800.
    private static let vte = Since(sextants: [7600], octants: [7800])

    /// By a `TERM` of the terminal's own, which names no version: what every
    /// version in use draws. kitty has drawn sextants since 0.19 (2020) and
    /// octants only since 0.40 (2025).
    private static let terms: [String: BlockMosaic] = ["xterm-kitty": .sextants, "xterm-ghostty": .sextants]

    static func detect(environment: [String: String]) -> (mosaic: BlockMosaic, step: DetectionStep) {
        func found(_ mosaic: BlockMosaic, by probe: String, _ value: String) -> (BlockMosaic, DetectionStep) {
            (mosaic, DetectionStep(probe: "blocks/\(probe)", result: "\(value) → \(mosaic.rawValue)"))
        }
        if let value = environment[override], let mosaic = BlockMosaic(rawValue: value) {
            return found(mosaic, by: override, value)
        }
        let term = environment["TERM"] ?? ""
        // A multiplexer keeps the variables of the terminal it was started
        // in, which need not be the one it is shown in now.
        if environment["TMUX"]?.isEmpty == false || term.hasPrefix("tmux") || term.hasPrefix("screen") {
            return found(.halves, by: "TERM", "multiplexer")
        }
        if let program = environment["TERM_PROGRAM"] {
            let version = numbers(environment["TERM_PROGRAM_VERSION"] ?? "")
            return found(programs[program]?.finest(at: version) ?? .halves, by: "TERM_PROGRAM", program)
        }
        if let mosaic = terms[term] { return found(mosaic, by: "TERM", term) }
        if let version = environment["VTE_VERSION"] {
            return found(vte.finest(at: numbers(version)), by: "VTE_VERSION", version)
        }
        return found(.halves, by: "TERM", term.isEmpty ? "(none)" : term)
    }

    /// The numbers a version begins with: `1.2.0-dev` is 1, 2, 0.
    private static func numbers(_ version: String) -> [Int] {
        version.prefix { $0.isNumber || $0 == "." }.split(separator: ".").compactMap { Int($0) }
    }
}
