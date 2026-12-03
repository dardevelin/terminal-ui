// The rows a `Text` is drawn in, decided once for the measurer and the
// renderer both. They drifted apart while each broke lines itself: the
// measurer word-wrapped the joined string on spaces, the renderer wrapped a
// styled run list on any whitespace, and a CRLF ended a row for one and not
// the other — a height measured one way and drawn another clips a message's
// last line, or leaves a stale one under it.
//
// The text is read as one run of characters, each with its display width
// (UAX #11: two cells for a wide ideograph or most emoji, none for a mark
// that joins the letter before it) and the span it came from. A row is at
// most two ranges of that run with an ellipsis between, so cutting never
// copies a character until the row is drawn, and a style survives the cut
// because each range is drawn from the spans it covers.

/// ASCII (ECMA-6) as the layout reads it from a byte, without a grapheme's
/// decoding or Unicode's property tables.
private enum ASCII {
    /// The graphic characters, space through tilde: each one byte of UTF-8
    /// and one cell (UAX #11 Narrow).
    static let printable: ClosedRange<UInt8> = 0x20...0x7E
    static let space: UInt8 = 0x20
    /// HT, LF, VT, FF and CR: with space, the ASCII characters Unicode's
    /// White_Space property holds, which `Character.isWhitespace` reads.
    static let whitespaceControls: ClosedRange<UInt8> = 0x09...0x0D
}

/// How a `Text` lays out its rows, as its environment says.
struct TextRowOptions: Sendable, Equatable {
    var wrap: TextWrapMode = .wrap
    var limits = TextLineLimits()
    var truncation: TextTruncationEdge = .tail
    var alignment: TextAlignment = .leading

    init() {}

    init(_ environment: EnvironmentValues?) {
        guard let environment else { return }
        wrap = environment.textWrap
        limits = environment.textLineLimits
        truncation = environment.truncationMode
        alignment = environment.multilineTextAlignment
    }
}

/// A run list laid out in rows of at most a given width.
struct TextRows {
    /// One drawn row: the characters at ``head``, an ellipsis when
    /// ``ellipsisStyle`` names the character whose span it is drawn in, then
    /// the characters at ``tail``.
    struct Row {
        var head: Range<Int>
        var ellipsisStyle: Int?
        var tail: Range<Int>

        init(_ characters: Range<Int>) {
            head = characters
            ellipsisStyle = nil
            tail = characters.upperBound..<characters.upperBound
        }

        init(head: Range<Int>, ellipsisStyle: Int, tail: Range<Int>) {
            self.head = head
            self.ellipsisStyle = ellipsisStyle
            self.tail = tail
        }
    }

    /// A row before a line limit: the row, the characters it stands for —
    /// all of its line when `.none` or `.truncate` kept the line to one row —
    /// and the logical line those lie in.
    private struct Entry {
        var row: Row
        var source: Range<Int>
        var line: Range<Int>
    }

    /// The marker a cut leaves.
    private static let ellipsis = "…"
    private static let ellipsisWidth = ellipsis.displayWidth

    private let spans: [TextSpan]
    private var characters: [Character] = []
    private var widths: [Int] = []
    /// Where each span's characters end in ``characters``.
    private var spanEnds: [Int] = []
    private(set) var rows: [Row] = []
    /// The rows the text takes: its rows, held to the line limits.
    private(set) var height = 0
    /// The text's width when it is one line that fits: its one row is drawn
    /// from the spans as they are, never read character by character.
    private var unbrokenWidth: Int?

    /// `spans` laid out in rows of at most `width` cells; a `width` of 0 or
    /// less leaves every line on one row, uncut.
    init(_ spans: [TextSpan], width: Int, options: TextRowOptions) {
        self.spans = spans
        // Most text on a screen is a label that fits its row. Whatever the
        // wrap mode and limits, that is one row holding all of it, so it
        // skips the flattening, the breaking and the rebuilt runs, which
        // otherwise cost a plain row a third more to draw.
        if let whole = Self.widthOfOneLine(spans, within: width) {
            unbrokenWidth = whole
            rows = [Row(0..<0)]
            height = options.limits.height(forRowCount: rows.count)
            return
        }
        flatten()
        guard !characters.isEmpty else {
            height = options.limits.reserved
            return
        }
        var entries: [Entry] = []
        for line in logicalLines() {
            entries.append(contentsOf: breakLine(line, width: width, wrap: options.wrap))
        }
        rows = limited(entries, maximum: options.limits.maximum, width: width,
                       edge: options.truncation)
        height = options.limits.height(forRowCount: rows.count)
    }

    /// A span list read as one line and cut to `width` with the ellipsis at
    /// `edge` — what ``TextLayout/truncate(_:width:edge:)`` returns for a
    /// list too wide to fit.
    init(truncating spans: [TextSpan], width: Int, edge: TextTruncationEdge) {
        self.spans = spans
        flatten()
        let all = 0..<characters.count
        rows = [elide(from: all, to: all, width: width, edge: edge)]
        height = 1
    }

    /// The cells `spans` take when they hold one line, not empty, at most
    /// `width` cells wide (any width when `width` is 0 or less) — else nil.
    /// A span of printable ASCII is one cell a byte, read without decoding
    /// a grapheme.
    private static func widthOfOneLine(_ spans: [TextSpan], within width: Int) -> Int? {
        var total = 0
        var isEmpty = true
        for span in spans {
            let bytes = span.text.utf8
            if bytes.allSatisfy(ASCII.printable.contains) {
                total += bytes.count
            } else {
                for character in span.text {
                    if character == "\n" || character == "\r\n" { return nil }
                    total += character.displayWidth
                }
            }
            isEmpty = isEmpty && bytes.isEmpty
            if width > 0 && total > width { return nil }
        }
        return isEmpty ? nil : total
    }

    private mutating func flatten() {
        characters.reserveCapacity(spans.reduce(0) { $0 + $1.text.utf8.count })
        for span in spans {
            for character in span.text {
                characters.append(character)
                widths.append(character.displayWidth)
            }
            spanEnds.append(characters.count)
        }
    }

    // MARK: - Lines into rows

    /// The ranges between line breaks. A CRLF is one character (UAX #29
    /// GB3), so it is compared for as well as a bare LF, as
    /// `CellBuffer.writeSpans` does.
    private func logicalLines() -> [Range<Int>] {
        var lines: [Range<Int>] = []
        var start = 0
        for index in characters.indices where characters[index] == "\n" || characters[index] == "\r\n" {
            lines.append(start..<index)
            start = index + 1
        }
        lines.append(start..<characters.count)
        return lines
    }

    private func breakLine(_ line: Range<Int>, width: Int, wrap: TextWrapMode) -> [Entry] {
        guard width > 0 else { return [Entry(row: Row(line), source: line, line: line)] }
        switch wrap {
        case .wrap:
            return wrapRows(line, width: width).map { Entry(row: Row($0), source: $0, line: line) }
        case .none:
            let clipped = line.lowerBound..<prefixEnd(line, cells: width)
            return [Entry(row: Row(clipped), source: line, line: line)]
        case .truncate(let edge):
            let row = cells(of: line) > width
                ? elide(from: line, to: line, width: width, edge: edge)
                : Row(line)
            return [Entry(row: row, source: line, line: line)]
        }
    }

    /// `line` broken at whitespace into rows of at most `width` cells.
    ///
    /// The whitespace a break falls in is the break: it is drawn on neither
    /// row, so an aligned row is aligned by its words. Whitespace the text
    /// opens a line with is content — an indent, a padded list marker — and
    /// stays. A word wider than the row breaks between characters, so it
    /// shows rather than vanishing; a character wider than the row takes a
    /// row of its own.
    private func wrapRows(_ line: Range<Int>, width: Int) -> [Range<Int>] {
        var rows: [Range<Int>] = []
        var rowStart = line.lowerBound
        // The end of the row's last word: whitespace after it is drawn only
        // if the line ends there.
        var wordEnd = line.lowerBound
        var used = 0
        var index = line.lowerBound
        while index < line.upperBound {
            let tokenStart = index
            let isSpace = Self.isWhitespace(characters[index])
            var tokenWidth = 0
            while index < line.upperBound && Self.isWhitespace(characters[index]) == isSpace {
                tokenWidth += widths[index]
                index += 1
            }
            if isSpace {
                if used + tokenWidth <= width {
                    used += tokenWidth
                } else {
                    if wordEnd > rowStart { rows.append(rowStart..<wordEnd) }
                    rowStart = index
                    wordEnd = index
                    used = 0
                }
                continue
            }
            if used + tokenWidth <= width {
                used += tokenWidth
                wordEnd = index
                continue
            }
            // A row holding only an indent keeps it, and the word breaks
            // after it, rather than leaving a blank row.
            if wordEnd > rowStart {
                rows.append(rowStart..<wordEnd)
                rowStart = tokenStart
                used = 0
            }
            for character in tokenStart..<index {
                if used + widths[character] > width && used > 0 {
                    rows.append(rowStart..<character)
                    rowStart = character
                    used = 0
                }
                used += widths[character]
            }
            wordEnd = index
        }
        // Whitespace at the line's end was written there, and is kept; a row
        // left empty by a break at the line's end is no row.
        if used > 0 || rows.isEmpty { rows.append(rowStart..<line.upperBound) }
        return rows
    }

    // MARK: - The line limit

    /// `entries` held to `maximum` rows. Past it, the rows `edge` gives up
    /// become one row that shows as much of them as fits around an
    /// ellipsis: `.tail` keeps the first rows and cuts the last one shown,
    /// `.head` keeps the last rows and cuts the first, `.middle` keeps rows
    /// at both ends — one more at the start when the count is odd — and
    /// cuts the row between.
    private func limited(_ entries: [Entry], maximum: Int?, width: Int,
                         edge: TextTruncationEdge) -> [Row] {
        guard let kept = maximum, entries.count > kept else { return entries.map(\.row) }
        let leading: Int
        switch edge {
        case .tail: leading = kept - 1
        case .head: leading = 0
        case .middle: leading = kept / 2
        }
        let trailing = kept - 1 - leading
        let first = entries[leading]
        let last = entries[entries.count - 1 - trailing]
        // What the cut row stands for runs from where the first row it
        // replaces starts to the end of that row's line, and from the start
        // of the last row's line to where that row ends: a cut row shows
        // as much of the text around the cut as fits.
        let cut = elide(from: first.source.lowerBound..<first.line.upperBound,
                        to: last.line.lowerBound..<last.source.upperBound,
                        width: width, edge: edge)
        return entries[..<leading].map(\.row) + [cut]
            + entries[(entries.count - trailing)...].map(\.row)
    }

    // MARK: - Cutting a row

    /// One row showing the start of `start` and the end of `end` either side
    /// of an ellipsis, `width` cells in all. `edge` says which gets the
    /// room: `.tail` the start, `.head` the end, `.middle` both, the start
    /// the extra cell, and either side giving the other what it cannot use.
    /// The ellipsis shows even when all of both fits, as it does where a
    /// line limit dropped the rows between. A `width` of 0 or less leaves
    /// room for all.
    private func elide(from start: Range<Int>, to end: Range<Int>, width: Int,
                       edge: TextTruncationEdge) -> Row {
        let wanted = (start: cells(of: start), end: cells(of: end))
        let available = width > 0 ? max(0, width - Self.ellipsisWidth) : wanted.start + wanted.end
        let room: (start: Int, end: Int)
        switch edge {
        case .tail: room = (available, 0)
        case .head: room = (0, available)
        case .middle:
            let startRoom = min(wanted.start, max((available + 1) / 2, available - wanted.end))
            room = (startRoom, available - startRoom)
        }
        // Whitespace against the ellipsis is dropped, as a wrap drops it at a
        // break: `ends in an…`, not `ends in an …`.
        var headEnd = prefixEnd(start, cells: room.start)
        while headEnd > start.lowerBound && Self.isWhitespace(characters[headEnd - 1]) { headEnd -= 1 }
        var tailStart = suffixStart(end, cells: room.end)
        while tailStart < end.upperBound && Self.isWhitespace(characters[tailStart]) { tailStart += 1 }
        let head = start.lowerBound..<headEnd
        let tail = tailStart..<end.upperBound
        // The ellipsis wears the style of the run the cut passes through.
        let style: Int
        if edge == .head {
            style = tail.lowerBound > end.lowerBound ? tail.lowerBound - 1 : tail.lowerBound
        } else {
            style = head.isEmpty || head.upperBound < start.upperBound
                ? head.upperBound : head.upperBound - 1
        }
        return Row(head: head, ellipsisStyle: style, tail: tail)
    }

    /// Where the longest start of `range` at most `cells` wide ends. A wide
    /// character that would cross the edge is left out whole, and a mark
    /// that joins a kept character is kept with it.
    private func prefixEnd(_ range: Range<Int>, cells: Int) -> Int {
        var used = 0
        var end = range.lowerBound
        while end < range.upperBound && used + widths[end] <= cells {
            used += widths[end]
            end += 1
        }
        return end
    }

    /// Where the longest end of `range` at most `cells` wide starts. A mark
    /// whose character was left out goes with it, rather than joining the
    /// ellipsis drawn before it.
    private func suffixStart(_ range: Range<Int>, cells: Int) -> Int {
        var used = 0
        var start = range.upperBound
        while start > range.lowerBound && used + widths[start - 1] <= cells {
            used += widths[start - 1]
            start -= 1
        }
        while start > range.lowerBound && start < range.upperBound && widths[start] == 0 {
            start += 1
        }
        return start
    }

    /// `Character.isWhitespace`, answered for ASCII from its byte: the
    /// property lookup was a measurable part of wrapping a screen of text.
    private static func isWhitespace(_ character: Character) -> Bool {
        guard let byte = character.asciiValue else { return character.isWhitespace }
        return byte == ASCII.space || ASCII.whitespaceControls.contains(byte)
    }

    private func cells(of range: Range<Int>) -> Int {
        widths[range].reduce(0, +)
    }

    // MARK: - Drawing

    /// The cells `row` takes.
    func width(of row: Row) -> Int {
        if let unbrokenWidth { return unbrokenWidth }
        return cells(of: row.head) + (row.ellipsisStyle == nil ? 0 : Self.ellipsisWidth) + cells(of: row.tail)
    }

    /// `row` as the runs it is drawn in, each in the style of the span its
    /// characters came from.
    func spans(of row: Row) -> [TextSpan] {
        if unbrokenWidth != nil { return spans }
        var out: [TextSpan] = []
        appendRuns(row.head, to: &out)
        if let style = row.ellipsisStyle {
            out.append(TextSpan(Self.ellipsis, copyingStyleOf: span(containing: style)))
        }
        appendRuns(row.tail, to: &out)
        return out
    }

    private func appendRuns(_ range: Range<Int>, to out: inout [TextSpan]) {
        var start = range.lowerBound
        var spanIndex = 0
        while start < range.upperBound {
            while spanEnds[spanIndex] <= start { spanIndex += 1 }
            let end = min(range.upperBound, spanEnds[spanIndex])
            out.append(spans[spanIndex].replacingText(String(characters[start..<end])))
            start = end
        }
    }

    private func span(containing index: Int) -> TextSpan? {
        let spanIndex = spanEnds.firstIndex { $0 > index } ?? spans.count - 1
        return spans.indices.contains(spanIndex) ? spans[spanIndex] : nil
    }
}
