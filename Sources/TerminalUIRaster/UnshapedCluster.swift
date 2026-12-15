/// How an engine with no shaper draws a grapheme cluster: as the scalars
/// of one spelling, the first a base glyph and each after it a combining
/// mark drawn over the base.
///
/// A terminal cell holds a whole cluster, and "e" + U+0301 is as common
/// there as "é". A font draws the precomposed letter best, so the cluster's
/// canonical composition (Unicode Standard Annex #15, NFC) is tried first,
/// then the cluster as written, whose marks a font without that letter can
/// still draw. A cluster that is not a base and its marks (an emoji
/// sequence, a skin tone, a flag, a variation selector, a spacing mark of
/// an Indic script) needs real shaping, and is drawn as its first scalar.
package enum UnshapedCluster {
    /// The spellings of `character` to draw, best first. The caller draws
    /// the first one every scalar of which one face maps; when none can
    /// be, the glyph is missing, so a mark the font lacks reaches the
    /// missing-glyph policy rather than vanishing.
    ///
    /// The composition is the standard library's own normalizer
    /// (`String._nfcCodeUnits`: public, though underscored, and part of
    /// the runtime's ABI; Swift 6.2 has no other), not Foundation's: Foundation
    /// would make this target depend on it, and on macOS it composes
    /// through CoreFoundation, on Linux through swift-corelibs. The
    /// standard library's tables are the same on both, and the Unicode
    /// stability policy fixes every composition of characters already
    /// encoded, so a picture's bytes do not depend on which Unicode
    /// version a system's standard library carries.
    package static func spellings(of character: Character) -> [[Unicode.Scalar]] {
        let written = Array(character.unicodeScalars)
        // A single scalar is drawn as itself: NFC would replace a
        // singleton such as U+212B ANGSTROM SIGN, which a font may draw
        // as it means to.
        guard let first = written.first, written.count > 1 else { return written.isEmpty ? [] : [written] }
        let composed = Array(String(decoding: String(character)._nfcCodeUnits, as: UTF8.self).unicodeScalars)
        var spellings: [[Unicode.Scalar]] = []
        for spelling in [composed, written] where isBaseAndMarks(spelling) && !spellings.contains(spelling) {
            spellings.append(spelling)
        }
        if !isBaseAndMarks(written) { spellings.append([first]) }
        return spellings
    }

    /// A base and only combining marks after it, each drawn on the pen
    /// the base leaves. Variation selectors and the combining grapheme
    /// joiner are marks by category but draw nothing (they are default
    /// ignorable), and ask for a presentation only shaping gives.
    static func isBaseAndMarks(_ spelling: [Unicode.Scalar]) -> Bool {
        spelling.dropFirst().allSatisfy(isCombiningMark)
    }

    static func isCombiningMark(_ scalar: Unicode.Scalar) -> Bool {
        let properties = scalar.properties
        guard !properties.isDefaultIgnorableCodePoint else { return false }
        switch properties.generalCategory {
        case .nonspacingMark, .enclosingMark: return true
        default: return false
        }
    }

    /// Where a mark's origin goes, in the units its advances are in: so
    /// that it ends on the pen the base leaves. A font's own marks have
    /// no advance and draw left of their origin (JetBrains Mono's every
    /// one), which puts them over the base; a mark given an advance is
    /// moved back by it, as HarfBuzz places marks when no GPOS table
    /// positions them (hb-ot-shape.cc, `zero_mark_widths_by_gdef` with
    /// `adjust_offsets_when_zeroing`). Marks stack on one pen: placing one
    /// mark over another is GPOS mark-to-mark work.
    package static func markOrigin(baseAdvance: Int, markAdvance: Int) -> Int {
        baseAdvance - markAdvance
    }
}
