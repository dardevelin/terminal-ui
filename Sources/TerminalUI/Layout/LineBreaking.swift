// Where a line of text may break: the Unicode Line Breaking Algorithm
// (UAX #14, https://www.unicode.org/reports/tr14/), rules LB2 to LB31 in
// their order, over the classes of the generated `LineBreakTable.swift`,
// which has made LB1's resolutions. Checked against every case of
// Unicode's LineBreakTest.txt.
//
// The layouts break at whitespace themselves — a break between two words
// needs no rule — and ask here only where a run of anything else may break:
// after the hyphen of "well-known" or the slash of a path, between two
// ideographs, never before the full stop that ends them.
//
// Text of class SA (Thai, Lao, Khmer, Myanmar) needs a dictionary to break
// between words; without one LB1 makes it alphabetic, so a run wider than
// the row breaks between characters as any long word does.

enum LineBreaking {
    /// The line-breaking classes left once LB1 has resolved the rest. The
    /// raw values are the generated table's.
    enum Class: UInt8 {
        case al, ak, ap, `as`, b2, ba, bb, bk, cb, cl, cm, cp, cr, eb, em
        case ex, gl, h2, h3, hh, hl, hy, id, `in`, `is`, jl, jt, jv, lf, nl
        case ns, nu, op, po, pr, qu, ri, sp, sy, vf, vi, wj, zw, zwj
    }

    /// Several classes, as a rule names them.
    private struct ClassSet: ExpressibleByArrayLiteral {
        private let bits: UInt64

        init(arrayLiteral elements: Class...) {
            bits = elements.reduce(0) { $0 | 1 << UInt64($1.rawValue) }
        }

        func contains(_ element: Class) -> Bool { bits >> UInt64(element.rawValue) & 1 == 1 }
    }

    /// A code point's class and what else the rules ask of it, as the
    /// table's words hold them.
    struct Properties {
        /// Bits below a run's first code point in a word of the table.
        static let bitWidth: UInt32 = 10
        private static let classMask: UInt32 = 0x3F
        private static let eastAsian: UInt32 = 1 << 6
        private static let initialQuote: UInt32 = 1 << 7
        private static let finalQuote: UInt32 = 1 << 8
        private static let unassignedPictograph: UInt32 = 1 << 9

        private let bits: UInt32

        init(tableWord: UInt32) { bits = tableWord }

        var lineBreakClass: Class { Class(rawValue: UInt8(bits & Self.classMask)) ?? .al }
        /// East Asian Width F, W or H.
        var isEastAsian: Bool { bits & Self.eastAsian != 0 }
        /// General_Category Pi.
        var isInitialQuote: Bool { bits & Self.initialQuote != 0 }
        /// General_Category Pf.
        var isFinalQuote: Bool { bits & Self.finalQuote != 0 }
        /// Extended_Pictographic, and General_Category Cn.
        var isUnassignedPictograph: Bool { bits & Self.unassignedPictograph != 0 }
    }

    static func properties(of scalar: Unicode.Scalar) -> Properties {
        let table = runs
        var low = 0
        var high = table.count
        while high - low > 1 {
            let middle = (low + high) / 2
            if table[middle] >> Properties.bitWidth <= scalar.value { low = middle } else { high = middle }
        }
        return Properties(tableWord: table[low])
    }

    /// A code point with the marks and joiners LB9 has it carry.
    private struct Unit {
        let start: Int
        let scalar: Unicode.Scalar
        let kind: Class
        let properties: Properties
        var endsWithJoiner: Bool
    }

    private static let hardBreaks: ClassSet = [.bk, .cr, .lf, .nl]
    /// What a mark after it does not attach to (LB9).
    private static let bearsNoMarks: ClassSet = [.bk, .cr, .lf, .nl, .sp, .zw]
    private static let beforeInitialQuote: ClassSet = [.bk, .cr, .lf, .nl, .op, .qu, .gl, .sp, .zw]
    private static let afterFinalQuote: ClassSet = [.sp, .gl, .wj, .cl, .qu, .cp, .ex, .is, .sy,
                                                    .bk, .cr, .lf, .nl, .zw]
    private static let beforeWordInitialHyphen: ClassSet = [.bk, .cr, .lf, .nl, .sp, .zw, .cb, .gl]
    private static let hyphens: ClassSet = [.hy, .hh]
    private static let letters: ClassSet = [.al, .hl]
    private static let closers: ClassSet = [.cl, .cp]
    private static let affixes: ClassSet = [.pr, .po]
    private static let ideographs: ClassSet = [.id, .eb, .em]
    private static let hangul: ClassSet = [.jl, .jv, .jt, .h2, .h3]
    private static let dottedCircle: Unicode.Scalar = "\u{25CC}"

    /// The offsets in `scalars` a line may, or must, break before: the ÷ of
    /// UAX #14, in order, without the one at the text's end (LB3).
    static func opportunities(in scalars: some Collection<Unicode.Scalar>) -> [Int] {
        var units: [Unit] = []
        units.reserveCapacity(scalars.count)
        for (offset, scalar) in scalars.enumerated() {
            let properties = Self.properties(of: scalar)
            var kind = properties.lineBreakClass
            if kind == .cm || kind == .zwj {
                let joins = kind == .zwj
                // LB9: a mark is part of what it follows.
                if let last = units.last, !bearsNoMarks.contains(last.kind) {
                    units[units.count - 1].endsWithJoiner = joins
                    continue
                }
                // LB10: one with nothing to attach to is a letter.
                kind = .al
                units.append(Unit(start: offset, scalar: scalar, kind: kind, properties: properties,
                                  endsWithJoiner: joins))
                continue
            }
            units.append(Unit(start: offset, scalar: scalar, kind: kind, properties: properties,
                              endsWithJoiner: false))
        }

        var breaks: [Int] = []
        // The last unit that is not a space, for the rules that hold across
        // spaces, and the regional indicators running up to it.
        var lastSolid: Int?
        var regionalIndicators = 0
        for index in units.indices.dropFirst() {
            let before = units[index - 1].kind
            if before != .sp { lastSolid = index - 1 }
            regionalIndicators = before == .ri ? regionalIndicators + 1 : 0
            if mayBreak(units, at: index, lastSolid: lastSolid, regionalIndicators: regionalIndicators) {
                breaks.append(units[index].start)
            }
        }
        return breaks
    }

    /// The offsets in `characters` a row may break before within `word`, a run
    /// of them without whitespace a line breaks at. Breaks fall between
    /// characters, never inside one. A hyphen or slash the word starts with
    /// stays with what it introduces, so `--filter` and `/usr` keep theirs:
    /// UAX #14 holds one hyphen so (LB20a), not two, and no slash.
    static func breaks(within word: Range<Int>, of characters: [Character]) -> [Int] {
        guard mayHoldBreak(word, of: characters) else { return [] }
        var scalars: [Unicode.Scalar] = []
        // The character each scalar starts, or nil inside one.
        var starts: [Int?] = []
        for index in word {
            for (position, scalar) in characters[index].unicodeScalars.enumerated() {
                scalars.append(scalar)
                starts.append(position == 0 ? index : nil)
            }
        }
        let introduced = word.first { characters[$0] != "-" && characters[$0] != "/" } ?? word.upperBound
        return opportunities(in: scalars).compactMap { starts[$0] }.filter { $0 > introduced }
    }

    /// Whether `word` could hold a break at all. Most do not — letters and
    /// digits, with punctuation after them — and are answered without
    /// looking a class up.
    private static func mayHoldBreak(_ word: Range<Int>, of characters: [Character]) -> Bool {
        for index in word {
            guard let byte = characters[index].asciiValue else { return true }
            let isPlain = switch byte {
            case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"),
                 UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "_"): true
            // Never a break before one (LB13, LB15d), and none after the last.
            case UInt8(ascii: "."), UInt8(ascii: ","), UInt8(ascii: ":"), UInt8(ascii: ";"), UInt8(ascii: "!"),
                 UInt8(ascii: "?"), UInt8(ascii: ")"): index == word.upperBound - 1
            default: false
            }
            if !isPlain { return true }
        }
        return false
    }

    /// Whether `character` is whitespace a line breaks at: not the no-break
    /// spaces, U+00A0, U+2007 and U+202F, which hold the words beside them
    /// together (class GL).
    static func isBreakingSpace(_ character: Character) -> Bool {
        guard let byte = character.asciiValue else {
            guard character.isWhitespace else { return false }
            return character != "\u{A0}" && character != "\u{2007}" && character != "\u{202F}"
        }
        // HT to CR, and space: ASCII's White_Space.
        return byte == 0x20 || (0x09...0x0D).contains(byte)
    }

    /// U+00AD SOFT HYPHEN: nothing to see, except as a hyphen where a row
    /// breaks at it (UAX #14 §5.4).
    static let softHyphen: Character = "\u{AD}"

    /// Whether a line may break between the unit at `index` and the one
    /// before it.
    private static func mayBreak(_ units: [Unit], at index: Int, lastSolid: Int?, regionalIndicators: Int) -> Bool {
        let left = units[index - 1], right = units[index]
        let before = left.kind, after = right.kind
        let next = index + 1 < units.count ? units[index + 1] : nil
        let previous = index >= 2 ? units[index - 2] : nil
        let solid = lastSolid.map { units[$0].kind }

        // LB4, LB5: hard breaks; a CRLF is one.
        if hardBreaks.contains(before) { return !(before == .cr && after == .lf) }
        // LB6, LB7
        if hardBreaks.contains(after) || after == .sp || after == .zw { return false }
        // LB8, LB8a
        if solid == .zw { return true }
        if left.endsWithJoiner { return false }
        // LB11, LB12, LB12a
        if before == .wj || after == .wj || before == .gl { return false }
        if after == .gl, before != .sp, before != .ba, !hyphens.contains(before) { return false }
        // LB13, LB14
        if closers.contains(after) || after == .ex || after == .sy { return false }
        if solid == .op { return false }
        // LB15a
        if solid == .qu, let lastSolid, units[lastSolid].properties.isInitialQuote,
           lastSolid == 0 || beforeInitialQuote.contains(units[lastSolid - 1].kind) { return false }
        // LB15b
        if after == .qu, right.properties.isFinalQuote,
           next.map({ afterFinalQuote.contains($0.kind) }) ?? true { return false }
        // LB15c, LB15d
        if after == .is { return before == .sp && next?.kind == .nu }
        // LB16, LB17, LB18
        if after == .ns, let solid, closers.contains(solid) { return false }
        if after == .b2, solid == .b2 { return false }
        if before == .sp { return true }
        // LB19, LB19a
        if after == .qu {
            if !right.properties.isInitialQuote || !left.properties.isEastAsian { return false }
            if !(next?.properties.isEastAsian ?? false) { return false }
        }
        if before == .qu {
            if !left.properties.isFinalQuote || !right.properties.isEastAsian { return false }
            if !(previous?.properties.isEastAsian ?? false) { return false }
        }
        // LB20, LB20a
        if before == .cb || after == .cb { return true }
        if hyphens.contains(before), letters.contains(after),
           previous.map({ beforeWordInitialHyphen.contains($0.kind) }) ?? true { return false }
        // LB21, LB21a, LB21b, LB22
        if after == .ba || hyphens.contains(after) || after == .ns || before == .bb { return false }
        if hyphens.contains(before), previous?.kind == .hl, after != .hl { return false }
        if before == .sy && after == .hl { return false }
        if after == .in { return false }
        // LB23, LB23a, LB24
        if letters.contains(before) && after == .nu || before == .nu && letters.contains(after) { return false }
        if before == .pr && ideographs.contains(after) || ideographs.contains(before) && after == .po { return false }
        if affixes.contains(before) && letters.contains(after)
            || letters.contains(before) && affixes.contains(after) { return false }
        // LB25
        if joinsNumber(units, at: index) { return false }
        // LB26, LB27
        switch (before, after) {
        case (.jl, .jl), (.jl, .jv), (.jl, .h2), (.jl, .h3), (.jv, .jv), (.jv, .jt), (.h2, .jv), (.h2, .jt),
             (.jt, .jt), (.h3, .jt):
            return false
        default: break
        }
        if hangul.contains(before) && after == .po || before == .pr && hangul.contains(after) { return false }
        // LB28, LB28a
        if letters.contains(before) && letters.contains(after) { return false }
        if joinsSyllable(units, at: index) { return false }
        // LB29, LB30
        if before == .is && letters.contains(after) { return false }
        if letters.contains(before) || before == .nu, after == .op, !right.properties.isEastAsian { return false }
        if before == .cp, !left.properties.isEastAsian, letters.contains(after) || after == .nu { return false }
        // LB30a, LB30b, LB31
        if before == .ri && after == .ri { return regionalIndicators.isMultiple(of: 2) }
        if after == .em, before == .eb || left.properties.isUnassignedPictograph { return false }
        return true
    }

    /// LB25: the two units are within one number, with its signs, currency
    /// marks and closing bracket.
    private static func joinsNumber(_ units: [Unit], at index: Int) -> Bool {
        let before = units[index - 1].kind, after = units[index].kind
        /// Whether a digit, then any number of separators, ends at `end`.
        func endsNumber(_ end: Int) -> Bool {
            var position = end
            while position >= 0, units[position].kind == .sy || units[position].kind == .is { position -= 1 }
            return position >= 0 && units[position].kind == .nu
        }
        switch after {
        case .po, .pr:
            return endsNumber(closers.contains(before) ? index - 2 : index - 1)
        case .nu:
            return affixes.contains(before) || before == .hy || before == .is || endsNumber(index - 1)
        case .op:
            guard affixes.contains(before), index + 1 < units.count else { return false }
            if units[index + 1].kind == .nu { return true }
            return units[index + 1].kind == .is && index + 2 < units.count && units[index + 2].kind == .nu
        default:
            return false
        }
    }

    /// LB28a: the two units are within one syllable of a Brahmic script.
    private static func joinsSyllable(_ units: [Unit], at index: Int) -> Bool {
        func isBase(_ position: Int, orSpacing: Bool = true) -> Bool {
            guard units.indices.contains(position) else { return false }
            let unit = units[position]
            return unit.kind == .ak || unit.scalar == dottedCircle || (orSpacing && unit.kind == .as)
        }
        let before = units[index - 1].kind, after = units[index].kind
        if before == .ap && isBase(index) { return true }
        if isBase(index - 1) && (after == .vf || after == .vi) { return true }
        if before == .vi && isBase(index - 2) && isBase(index, orSpacing: false) { return true }
        return isBase(index - 1) && isBase(index) && index + 1 < units.count && units[index + 1].kind == .vf
    }
}
