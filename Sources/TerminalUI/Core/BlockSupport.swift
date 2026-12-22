/// Which terminals draw sextants and octants themselves, and since when.
///
/// A terminal that leaves them to a font shows a box or a gap where the font
/// has none, so only one known to draw them is given them. Each version here
/// is the first whose own source draws every character the mosaic uses.
enum BlockSupport {
    static let override = "TERMINALUI_BLOCKS"

    /// What the environment says.
    struct Finding {
        var mosaic: BlockMosaic
        /// The terminal's own word for its version might say more.
        var isInDoubt = false
        var step: DetectionStep
    }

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

    /// By the name a terminal gives itself, in lower case: in `TERM_PROGRAM`,
    /// or in its answer to XTVERSION. WezTerm's versions begin with their
    /// date; the octants came after its last release, 20240203. Rio draws
    /// the octants but not the upper quarter block (U+1FB82) among them.
    /// VTE is GNOME Terminal's and its kin's, 0.78.0 written 7800.
    private static let terminals: [String: Since] = [
        "kitty": Since(sextants: [0, 19], octants: [0, 40]),
        "ghostty": Since(sextants: [0], octants: [1, 1, 1]),
        "foot": Since(sextants: [1, 7], octants: [1, 20]),
        "wezterm": Since(sextants: [20_210_814], octants: [20_250_208]),
        "rio": Since(sextants: [0, 2, 13], octants: nil),
        "vte": Since(sextants: [7600], octants: [7800]),
    ]

    /// By a `TERM` of the terminal's own, which names no version: what every
    /// version in use draws, sextants having come in 2021 or before.
    private static let terms: [String: (terminal: String, mosaic: BlockMosaic)] = [
        "xterm-kitty": ("kitty", .sextants), "xterm-ghostty": ("ghostty", .sextants),
        "foot": ("foot", .sextants), "foot-extra": ("foot", .sextants),
    ]

    /// Programs whose word would change nothing: a multiplexer answers for
    /// itself and not for what it is shown in, and the others draw neither
    /// mosaic in any version.
    private static let settledPrograms: Set<String> = ["tmux", "screen", "apple_terminal", "iterm.app"]

    static func detect(environment: [String: String]) -> Finding {
        func found(_ mosaic: BlockMosaic, by probe: String, _ value: String, inDoubt: Bool = false) -> Finding {
            Finding(mosaic: mosaic, isInDoubt: inDoubt,
                    step: DetectionStep(probe: "blocks/\(probe)", result: "\(value) → \(mosaic.rawValue)"))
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
        let own = terms[term]
        // Only a terminal that parses as xterm does is sure to pass over a
        // query it does not know rather than show it.
        let canBeAsked = term.hasPrefix("xterm") || own != nil
        // kitty and foot set no TERM_PROGRAM: beside a TERM of their own,
        // another terminal's is the one they were started from.
        if let program = environment["TERM_PROGRAM"], own == nil || own?.terminal == program.lowercased() {
            let name = program.lowercased()
            if let since = terminals[name] {
                return found(since.finest(at: numbers(environment["TERM_PROGRAM_VERSION"] ?? "")),
                             by: "TERM_PROGRAM", program)
            }
            return found(.halves, by: "TERM_PROGRAM", program,
                         inDoubt: canBeAsked && !settledPrograms.contains(name))
        }
        if let own { return found(own.mosaic, by: "TERM", term, inDoubt: true) }
        if let version = environment["VTE_VERSION"], let vte = terminals["vte"] {
            return found(vte.finest(at: numbers(version)), by: "VTE_VERSION", version)
        }
        return found(.halves, by: "TERM", term.isEmpty ? "(none)" : term, inDoubt: canBeAsked)
    }

    /// The finest mosaic of the terminal that calls itself `version`, as
    /// `kitty(0.40.0)` or `ghostty 1.2.0`; nil for one not known.
    static func finest(terminalVersion version: String) -> BlockMosaic? {
        let name = version.prefix { $0 != "(" && $0 != " " }
        return terminals[name.lowercased()]?.finest(at: numbers(String(version.dropFirst(name.count + 1))))
    }

    /// The numbers a version begins with: `1.2.0-dev` is 1, 2, 0.
    private static func numbers(_ version: String) -> [Int] {
        version.prefix { $0.isNumber || $0 == "." }.split(separator: ".").compactMap { Int($0) }
    }
}
