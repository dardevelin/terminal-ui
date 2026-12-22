// Word-aware line wrapping — the shared text-layout primitive.
//
// Mirrors SwiftUI / CoreText's `kCTLineBreakByWordWrapping`, the
// default break mode for Apple's `Text` (per the wrap research
// 2026-04-25 saved to `reference_swiftui_observation_research.md`)
// and the behaviour Apple HIG prescribes for "text view"
// content (`apple-hig/components/text-fields.md` §"Adjust line breaks
// according to field needs"):
//
//   "Default behavior: System clips text extending beyond field
//    bounds. Alternatives: Wrap text to new line at character or
//    word level; truncate with ellipsis at beginning, middle, or
//    end."
//
// Word level wrap is the reading-friendly default for any view
// holding "larger amounts of text" — TextArea, PromptInput, and any
// long-content `Text`. Single-line `TextInput` keeps the
// character-clip default per HIG.
//
// Algorithm: tokenise into runs of spaces and the pieces of words between
// them that `LineBreaking` (UAX #14) allows a break at — after a hyphen or
// a path's slash, between ideographs — then pack tokens into ≤`width`
// chunks. A piece longer than `width` (an identifier) hard-breaks at
// character level so it remains visible; a boundary space is dropped where
// wrapping forces a new chunk so wrapped lines don't start with a stray
// leading space.
/// Namespace for the shared text-layout primitives — word-aware wrapping
/// used by `Text`, ``TextArea``, and ``PromptInput``.
public enum TextLayout {

    /// Wraps `line` into chunks of ≤`width` cells, breaking at whitespace
    /// and, within a word, where the Unicode Line Breaking Algorithm (UAX
    /// #14) allows it: after a hyphen or a path's slash, between two
    /// ideographs, not beside a no-break space. Empty input yields one empty chunk so
    /// the row remains navigable. `width <= 0` returns `[line]`
    /// unchanged (no-wrap).
    ///
    /// Reassembly contract: `chunks.joined()` reproduces the source
    /// EXACTLY for spaceless input. For input with spaces, at most
    /// one space per wrap boundary may be dropped; the non-space
    /// character sequence always reproduces the source.
    public static func wrapWords(_ line: String, width: Int) -> [String] {
        let characters = Array(line)
        return wordWrapRows(characters, width: width).map { String(characters[$0]) }
    }

    /// Slice `s` into chunks each ≤`width` cells. Used as a fallback
    /// for tokens longer than `width` and for spaceless input.
    /// Reassembly is exact (every character lands in exactly one chunk).
    /// CJK / emoji are measured as 2 cells per grapheme; combining
    /// marks as 0 cells. A 2-cell character at a chunk boundary moves
    /// to the next chunk rather than overflowing.
    public static func charStrideChunks(_ s: String, width: Int) -> [String] {
        guard width > 0 else { return [s] }
        let characters = Array(s)
        return strideRows(characters.map(\.displayWidth), in: 0..<characters.count, width: width)
            .map { String(characters[$0]) }
    }

    /// The characters each row of ``wrapWords(_:width:)`` holds, as offsets
    /// into `characters` — the wrap itself, which `wrapWords` turns into
    /// strings. An editor keeps the offsets: they say which character a
    /// row's cell shows, and where whitespace the wrap dropped lies, between
    /// one row's end and the next row's start.
    static func wordWrapRows(_ characters: [Character], width: Int) -> [Range<Int>] {
        guard width > 0 else { return [0..<characters.count] }
        guard !characters.isEmpty else { return [0..<0] }
        let widths = characters.map(\.displayWidth)
        var rows: [Range<Int>] = []
        var current = 0..<0
        var currentWidth = 0
        var tokenStart = 0
        // Where the word being read may break, the last first.
        var pieceEnds: [Int] = []
        while tokenStart < characters.count {
            // Spaces are kept as their own tokens so trailing/leading
            // spaces inside the line are preserved when they fit, and
            // dropped only at wrap boundaries.
            let isSpace = characters[tokenStart] == " "
            if pieceEnds.isEmpty {
                let end = characters[tokenStart...].firstIndex { ($0 == " ") != isSpace } ?? characters.count
                pieceEnds = [end]
                if !isSpace { pieceEnds += LineBreaking.breaks(within: tokenStart..<end, of: characters).reversed() }
            }
            let token = tokenStart..<pieceEnds.removeLast()
            let tokenWidth = widths[token].reduce(0, +)
            tokenStart = token.upperBound

            // Long word: flush current and hard-break at char level.
            // displayWidth means CJK / emoji measure correctly.
            if tokenWidth > width {
                if !current.isEmpty { rows.append(current) }
                rows.append(contentsOf: strideRows(widths, in: token, width: width))
                current = token.upperBound..<token.upperBound
                currentWidth = 0
                continue
            }

            if currentWidth + tokenWidth <= width {
                current = (current.isEmpty ? token.lowerBound : current.lowerBound)..<token.upperBound
                currentWidth += tokenWidth
            } else {
                if !current.isEmpty { rows.append(current) }
                // Pure-space token at a wrap boundary — drop it so the
                // new row starts cleanly.
                current = isSpace ? token.upperBound..<token.upperBound : token
                currentWidth = isSpace ? 0 : tokenWidth
            }
        }
        if !current.isEmpty { rows.append(current) }
        return rows.isEmpty ? [0..<0] : rows
    }

    /// `range` of characters, `widths` cells each, cut into rows of at most
    /// `width` cells — a row takes one character whatever its width, so a
    /// glyph wider than the row still shows.
    private static func strideRows(_ widths: [Int], in range: Range<Int>, width: Int) -> [Range<Int>] {
        var rows: [Range<Int>] = []
        var rowStart = range.lowerBound
        var rowWidth = 0
        for index in range {
            if rowWidth + widths[index] > width && index > rowStart {
                rows.append(rowStart..<index)
                rowStart = index
                rowWidth = 0
            }
            rowWidth += widths[index]
        }
        if rowStart < range.upperBound { rows.append(rowStart..<range.upperBound) }
        return rows.isEmpty ? [range] : rows
    }
}

// MARK: - Span-aware truncation

extension TextLayout {

    /// Shorten a styled run list to `width` cells, marking the elision with
    /// `…` and preserving each surviving span's own style.
    ///
    /// The string-level twin is ``LineBreakMode/apply(to:width:)``; a status
    /// row like `● gopls  not started` is a span list, not a string, so
    /// truncating it through the string path would flatten three colors into
    /// one. Cutting is display-width aware for the same reason wrapping is —
    /// a 2-cell ideograph at the boundary is dropped whole rather than
    /// leaving half a cell.
    ///
    /// The ellipsis inherits the style of the span it interrupts, so a cut
    /// through dim trailing detail stays dim rather than jumping to the
    /// color of whichever run happened to come first.
    public static func truncate(
        _ spans: [TextSpan],
        width: Int,
        edge: TextTruncationEdge
    ) -> [TextSpan] {
        guard width > 0 else { return [] }
        guard spans.reduce(0, { $0 + $1.text.displayWidth }) > width else { return spans }
        let lines = TextRows(truncating: spans, width: width, edge: edge)
        return lines.spans(of: lines.rows[0])
    }

    /// The leading `width` cells of `spans`, cutting the final span mid-run
    /// when the boundary falls inside it.
    static func prefix(_ spans: [TextSpan], width: Int) -> [TextSpan] {
        guard width > 0 else { return [] }
        var out: [TextSpan] = []
        var used = 0
        for span in spans {
            let spanWidth = span.text.displayWidth
            if used + spanWidth <= width {
                out.append(span)
                used += spanWidth
                if used == width { break }
                continue
            }
            var kept = ""
            for character in span.text {
                let cellWidth = character.displayWidth
                if used + cellWidth > width { break }
                kept.append(character)
                used += cellWidth
            }
            if !kept.isEmpty { out.append(span.replacingText(kept)) }
            break
        }
        return out
    }
}

extension TextSpan {
    /// Same styling, different text — used when truncation cuts a run.
    func replacingText(_ newText: String) -> TextSpan {
        TextSpan(newText, foreground: foreground, background: background,
                 bold: bold, italic: italic, underline: underline)
    }

    /// A span carrying `text` with `source`'s styling (unstyled if nil).
    init(_ text: String, copyingStyleOf source: TextSpan?) {
        self.init(text,
                  foreground: source?.foreground, background: source?.background,
                  bold: source?.bold, italic: source?.italic, underline: source?.underline)
    }
}

// MARK: - Span-aware wrapping

extension TextLayout {

    /// Wrap a styled run list into rows of at most `width` cells, breaking at
    /// whitespace — the rows a `Text` of these spans is drawn in.
    ///
    /// The string twin is not enough on its own: a paragraph carrying any
    /// styling at all is a run list, and re-joining it to wrap would throw
    /// away which characters were bold or coloured. Breaking per character
    /// instead — which is what a naive cell-by-cell writer does — reflows the
    /// same sentence differently depending on whether part of it happens to be
    /// emphasised, and disagrees with the measurer, which counts word-wrapped
    /// rows for styled and unstyled text alike.
    ///
    /// Embedded newlines start a new row. A word longer than `width` breaks at
    /// a character boundary so it stays visible rather than vanishing.
    /// `width <= 0` returns the input as a single row.
    public static func wrap(_ spans: [TextSpan], width: Int) -> [[TextSpan]] {
        guard width > 0 else { return [spans] }
        let lines = TextRows(spans, width: width, options: TextRowOptions())
        return lines.rows.isEmpty ? [[]] : lines.rows.map(lines.spans(of:))
    }
}
