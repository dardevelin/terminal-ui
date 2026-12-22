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
    /// the characters at ``tail``, and a hyphen when ``isHyphenated``.
    struct Row {
        var head: Range<Int>
        var ellipsisStyle: Int?
        var tail: Range<Int>
        /// Whether the row breaks at a soft hyphen, which shows.
        var isHyphenated = false
        /// The cells the row takes, the ellipsis and hyphen included.
        var cells = 0

        init(_ characters: Range<Int>, cells: Int, isHyphenated: Bool = false) {
            head = characters
            self.cells = cells
            self.isHyphenated = isHyphenated
            ellipsisStyle = nil
            tail = characters.upperBound..<characters.upperBound
        }

        init(head: Range<Int>, ellipsisStyle: Int, tail: Range<Int>, cells: Int) {
            self.cells = cells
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
    /// What a soft hyphen a row breaks at is drawn as.
    private static let hyphen = "-"
    private static let hyphenWidth = 1

    private let spans: [TextSpan]
    /// The text read into characters, unless its one row is all of it.
    let text: PreparedText?
    private(set) var rows: [Row] = []
    /// The rows the text takes: its rows, held to the line limits.
    private(set) var height = 0

    /// `spans` laid out in rows of at most `width` cells; a `width` of 0 or
    /// less leaves every line on one row, uncut.
    init(_ spans: [TextSpan], width: Int, options: TextRowOptions) {
        if let whole = Self.widthOfOneLine(spans, within: width) {
            self.init(unbroken: spans, width: whole, options: options)
        } else {
            self.init(PreparedText(spans), width: width, options: options)
        }
    }

    /// `spans`, one line `width` cells wide that fits its row: drawn as they
    /// are, never read character by character.
    init(unbroken spans: [TextSpan], width: Int, options: TextRowOptions) {
        self.spans = spans
        text = nil
        rows = [Row(0..<0, cells: width)]
        height = options.limits.height(forRowCount: rows.count)
    }

    /// `text` laid out in rows of at most `width` cells.
    init(_ text: PreparedText, width: Int, options: TextRowOptions) {
        spans = text.spans
        self.text = text
        guard text.count > 0 else {
            height = options.limits.reserved
            return
        }
        var entries: [Entry] = []
        for line in text.lines.indices {
            entries.append(contentsOf: Self.breakLine(line, of: text, width: width, wrap: options.wrap))
        }
        rows = Self.limited(entries, of: text, maximum: options.limits.maximum, width: width,
                            edge: options.truncation)
        height = options.limits.height(forRowCount: rows.count)
    }

    /// A span list read as one line and cut to `width` with the ellipsis at
    /// `edge` — what ``TextLayout/truncate(_:width:edge:)`` returns for a
    /// list too wide to fit.
    init(truncating spans: [TextSpan], width: Int, edge: TextTruncationEdge) {
        let text = PreparedText(spans)
        self.spans = text.spans
        self.text = text
        let all = 0..<text.count
        rows = [Self.elide(from: all, to: all, of: text, width: width, edge: edge)]
        height = 1
    }

    /// The cells `spans` take when they hold one line, not empty, at most
    /// `width` cells wide (any width when `width` is 0 or less) — else nil.
    /// A span of printable ASCII is one cell a byte, read without decoding
    /// a grapheme. A line with a soft hyphen is not drawn as it is written.
    static func widthOfOneLine(_ spans: [TextSpan], within width: Int) -> Int? {
        var total = 0
        var isEmpty = true
        for span in spans {
            let bytes = span.text.utf8
            if bytes.allSatisfy(ASCII.printable.contains) {
                total += bytes.count
            } else {
                for character in span.text {
                    if character == "\n" || character == "\r\n" || character == LineBreaking.softHyphen { return nil }
                    total += character.displayWidth
                }
            }
            isEmpty = isEmpty && bytes.isEmpty
            if width > 0 && total > width { return nil }
        }
        return isEmpty ? nil : total
    }

    // MARK: - Lines into rows

    private static func breakLine(_ index: Int, of text: PreparedText, width: Int, wrap: TextWrapMode) -> [Entry] {
        let line = text.lines[index]
        let whole = Entry(row: Row(line, cells: text.cells(of: line)), source: line, line: line)
        guard width > 0 else { return [whole] }
        switch wrap {
        case .wrap:
            return wrapRows(index, of: text, width: width).map { Entry(row: $0, source: $0.head, line: line) }
        case .none:
            let clipped = line.lowerBound..<prefixEnd(line, of: text, cells: width)
            return [Entry(row: Row(clipped, cells: text.cells(of: clipped)), source: line, line: line)]
        case .truncate(let edge):
            guard whole.row.cells > width else { return [whole] }
            return [Entry(row: elide(from: line, to: line, of: text, width: width, edge: edge),
                          source: line, line: line)]
        }
    }

    /// Line `index` broken into rows of at most `width` cells: at whitespace, and
    /// inside a run of anything else where ``LineBreaking`` allows it.
    ///
    /// The whitespace a break falls in is the break: it is drawn on neither
    /// row, so an aligned row is aligned by its words. Whitespace the text
    /// opens a line with is content — an indent, a padded list marker — and
    /// stays. A piece wider than the row breaks between characters, so it
    /// shows rather than vanishing; a character wider than the row takes a
    /// row of its own.
    private static func wrapRows(_ index: Int, of text: PreparedText, width: Int) -> [Row] {
        let line = text.lines[index]
        var packing = RowPacking(text, from: line.lowerBound, width: width)
        for piece in text.pieces[index] {
            if piece.isSpace { packing.add(space: piece) } else { packing.add(piece) }
        }
        return packing.finish(at: line.upperBound)
    }

    /// Rows filled a piece at a time, each breaking at the last place it may.
    private struct RowPacking {
        /// A place the row may break: where it would end, where the next row
        /// would start — the whitespace between is drawn on neither — and
        /// the cells from the row's start to each.
        private struct Break {
            var end: Int
            var endCells = 0
            var resume: Int
            var resumeCells = 0
            var showsHyphen = false
        }

        let text: PreparedText
        let width: Int
        private var rows: [Row] = []
        private var rowStart: Int
        private var used = 0
        private var lastBreak: Break
        /// The last piece, when the row may not break after it for want of
        /// a cell for its hyphen.
        private var unbreakable: PreparedText.Piece?

        init(_ text: PreparedText, from start: Int, width: Int) {
            self.text = text
            self.width = width
            rowStart = start
            lastBreak = Break(end: start, resume: start)
        }

        private mutating func startRow(at index: Int, cells: Int) {
            rowStart = index
            used = cells
            lastBreak = Break(end: index, resume: index)
        }

        private mutating func endRow() {
            guard lastBreak.end > rowStart else { return }
            rows.append(Row(rowStart..<lastBreak.end,
                            cells: lastBreak.endCells + (lastBreak.showsHyphen ? TextRows.hyphenWidth : 0),
                            isHyphenated: lastBreak.showsHyphen))
        }

        mutating func add(space: PreparedText.Piece) {
            // The end of a word is a break, and shows no hyphen.
            if unbreakable != nil {
                lastBreak.end = space.characters.lowerBound
                lastBreak.endCells = used
            }
            unbreakable = nil
            lastBreak.showsHyphen = false
            guard used + space.cells <= width else {
                endRow()
                startRow(at: space.characters.upperBound, cells: 0)
                return
            }
            used += space.cells
            lastBreak.resume = space.characters.upperBound
            lastBreak.resumeCells = used
        }

        mutating func add(_ piece: PreparedText.Piece) {
            // A row holding only an indent keeps it, and the piece breaks
            // after it, rather than leaving a blank row.
            while used + piece.cells > width && lastBreak.end > rowStart {
                endRow()
                startRow(at: lastBreak.resume, cells: used - lastBreak.resumeCells)
                // What the row could not break after for want of a cell, one
                // that starts with it may.
                if let held = unbreakable { mayBreak(after: held) }
            }
            if used + piece.cells > width {
                for index in piece.characters {
                    let cells = text.cells(at: index)
                    if used + cells > width && used > 0 {
                        rows.append(Row(rowStart..<index, cells: used))
                        startRow(at: index, cells: 0)
                    }
                    used += cells
                }
            } else {
                used += piece.cells
            }
            mayBreak(after: piece)
        }

        /// Notes that the row, which `piece` was added to last, may break
        /// there — when it has room for the hyphen that would show.
        private mutating func mayBreak(after piece: PreparedText.Piece) {
            guard !piece.breaksWithHyphen || used + TextRows.hyphenWidth <= width else {
                unbreakable = piece
                return
            }
            unbreakable = nil
            let end = piece.characters.upperBound
            lastBreak = Break(end: end, endCells: used, resume: end, resumeCells: used,
                              showsHyphen: piece.breaksWithHyphen)
        }

        /// The rows, the last ending at `end`. Whitespace at the line's end
        /// was written there, and is kept; a row left empty by a break at
        /// the line's end is no row.
        mutating func finish(at end: Int) -> [Row] {
            if used > 0 || rows.isEmpty { rows.append(Row(rowStart..<end, cells: used)) }
            return rows
        }
    }

    // MARK: - The line limit

    /// `entries` held to `maximum` rows. Past it, the rows `edge` gives up
    /// become one row that shows as much of them as fits around an
    /// ellipsis: `.tail` keeps the first rows and cuts the last one shown,
    /// `.head` keeps the last rows and cuts the first, `.middle` keeps rows
    /// at both ends — one more at the start when the count is odd — and
    /// cuts the row between.
    private static func limited(_ entries: [Entry], of text: PreparedText, maximum: Int?, width: Int,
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
                        of: text, width: width, edge: edge)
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
    private static func elide(from start: Range<Int>, to end: Range<Int>, of text: PreparedText, width: Int,
                              edge: TextTruncationEdge) -> Row {
        let wanted = (start: text.cells(of: start), end: text.cells(of: end))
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
        var headEnd = prefixEnd(start, of: text, cells: room.start)
        while headEnd > start.lowerBound && text.isSpace(at: headEnd - 1) { headEnd -= 1 }
        var tailStart = suffixStart(end, of: text, cells: room.end)
        while tailStart < end.upperBound && text.isSpace(at: tailStart) { tailStart += 1 }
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
        return Row(head: head, ellipsisStyle: style, tail: tail,
                   cells: text.cells(of: head) + ellipsisWidth + text.cells(of: tail))
    }

    /// Where the longest start of `range` at most `cells` wide ends. A wide
    /// character that would cross the edge is left out whole, and a mark
    /// that joins a kept character is kept with it.
    private static func prefixEnd(_ range: Range<Int>, of text: PreparedText, cells: Int) -> Int {
        var used = 0
        var end = range.lowerBound
        while end < range.upperBound && used + text.cells(at: end) <= cells {
            used += text.cells(at: end)
            end += 1
        }
        return end
    }

    /// Where the longest end of `range` at most `cells` wide starts. A mark
    /// whose character was left out goes with it, rather than joining the
    /// ellipsis drawn before it.
    private static func suffixStart(_ range: Range<Int>, of text: PreparedText, cells: Int) -> Int {
        var used = 0
        var start = range.upperBound
        while start > range.lowerBound && used + text.cells(at: start - 1) <= cells {
            used += text.cells(at: start - 1)
            start -= 1
        }
        while start > range.lowerBound && start < range.upperBound && text.cells(at: start) == 0 {
            start += 1
        }
        return start
    }

    // MARK: - Drawing

    /// `row` as the runs it is drawn in, each in the style of the span its
    /// characters came from.
    func spans(of row: Row) -> [TextSpan] {
        guard let text else { return spans }
        var out: [TextSpan] = []
        text.appendRuns(row.head, to: &out)
        if let style = row.ellipsisStyle {
            out.append(TextSpan(Self.ellipsis, copyingStyleOf: text.span(containing: style)))
        }
        text.appendRuns(row.tail, to: &out)
        if row.isHyphenated {
            out.append(TextSpan(Self.hyphen, copyingStyleOf: text.span(containing: row.head.upperBound - 1)))
        }
        return out
    }
}
