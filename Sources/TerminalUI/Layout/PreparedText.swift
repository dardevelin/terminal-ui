// What a text's rows are worked out from, whatever the width: which
// characters it holds, the cells each takes, and the pieces a line may be
// broken into. Reading that — segmenting graphemes, looking up widths and
// line-breaking classes — is nearly all of what wrapping costs, and none of
// it depends on the row's width, so it is done once and laying out at a
// width is adding up cells. The split is Pretext's
// (https://github.com/chenglou/pretext).

/// A run list read once, to be laid out at any width.
final class PreparedText {
    /// One character: where it ends in its span, and what it takes to draw.
    private struct Glyph {
        /// The UTF-8 offset its span's text continues at after it.
        let end: UInt32
        let cells: UInt8
        /// Whitespace a line breaks at.
        let isSpace: Bool
        let isSoftHyphen: Bool
    }

    /// A run a line is not broken inside, unless the run alone is wider than
    /// a row.
    struct Piece {
        let characters: Range<Int>
        let cells: Int
        /// Whitespace, which a break it falls in drops.
        let isSpace: Bool
        /// Ends at a soft hyphen inside a word: a row that breaks after it
        /// shows one.
        let breaksWithHyphen: Bool
    }

    let spans: [TextSpan]
    private let glyphs: [Glyph]
    /// Where each span's characters end in ``glyphs``.
    private let spanEnds: [Int]
    /// The ranges between line breaks.
    let lines: [Range<Int>]
    /// Each line's pieces, in order.
    let pieces: [[Piece]]

    var count: Int { glyphs.count }

    init(_ spans: [TextSpan]) {
        var characters: [Character] = []
        var glyphs: [Glyph] = []
        var spanEnds: [Int] = []
        let byteCount = spans.reduce(0) { $0 + $1.text.utf8.count }
        characters.reserveCapacity(byteCount)
        glyphs.reserveCapacity(byteCount)
        // A row's text is cut from its span by UTF-8 offset, which takes a
        // native string to be one step.
        self.spans = spans.map { span in
            var text = span.text
            text.makeContiguousUTF8()
            return span.replacingText(text)
        }
        for span in self.spans {
            var end = 0
            for character in span.text {
                end += character.utf8.count
                let isSoftHyphen = character == LineBreaking.softHyphen
                characters.append(character)
                glyphs.append(Glyph(end: UInt32(end), cells: isSoftHyphen ? 0 : UInt8(character.displayWidth),
                                    isSpace: LineBreaking.isBreakingSpace(character), isSoftHyphen: isSoftHyphen))
            }
            spanEnds.append(glyphs.count)
        }
        self.glyphs = glyphs
        self.spanEnds = spanEnds
        lines = Self.lines(of: characters)
        pieces = lines.map { Self.pieces(of: $0, glyphs: glyphs, characters: characters) }
    }

    /// A CRLF is one character (UAX #29 GB3), so it is compared for as well
    /// as a bare LF, as `CellBuffer.writeSpans` does.
    private static func lines(of characters: [Character]) -> [Range<Int>] {
        guard !characters.isEmpty else { return [] }
        var lines: [Range<Int>] = []
        var start = 0
        for index in characters.indices where characters[index] == "\n" || characters[index] == "\r\n" {
            lines.append(start..<index)
            start = index + 1
        }
        lines.append(start..<characters.count)
        return lines
    }

    private static func pieces(of line: Range<Int>, glyphs: [Glyph], characters: [Character]) -> [Piece] {
        var pieces: [Piece] = []
        var index = line.lowerBound
        while index < line.upperBound {
            let start = index
            let isSpace = glyphs[index].isSpace
            while index < line.upperBound && glyphs[index].isSpace == isSpace { index += 1 }
            var pieceStart = start
            for end in (isSpace ? [] : LineBreaking.breaks(within: start..<index, of: characters)) + [index] {
                let range = pieceStart..<end
                pieces.append(Piece(characters: range, cells: glyphs[range].reduce(0) { $0 + Int($1.cells) },
                                    isSpace: isSpace, breaksWithHyphen: end < index && glyphs[end - 1].isSoftHyphen))
                pieceStart = end
            }
        }
        return pieces
    }

    func cells(at index: Int) -> Int { Int(glyphs[index].cells) }

    func cells(of range: Range<Int>) -> Int {
        glyphs[range].reduce(0) { $0 + Int($1.cells) }
    }

    func isSpace(at index: Int) -> Bool { glyphs[index].isSpace }

    /// Adds the characters of `range` to `out` as the runs they are drawn
    /// in, each in the style of the span it came from.
    func appendRuns(_ range: Range<Int>, to out: inout [TextSpan]) {
        guard !range.isEmpty else { return }
        var start = range.lowerBound
        var spanIndex = self.spanIndex(containing: start)
        while start < range.upperBound {
            while spanEnds[spanIndex] <= start { spanIndex += 1 }
            let end = min(range.upperBound, spanEnds[spanIndex])
            let first = spanIndex == 0 ? 0 : spanEnds[spanIndex - 1]
            let source = spans[spanIndex].text
            let from = start == first ? 0 : Int(glyphs[start - 1].end)
            let utf8 = source.utf8
            let lower = utf8.index(utf8.startIndex, offsetBy: from)
            let upper = utf8.index(lower, offsetBy: Int(glyphs[end - 1].end) - from)
            var text = String(source[lower..<upper])
            if glyphs[start..<end].contains(where: \.isSoftHyphen) {
                text.removeAll { $0 == LineBreaking.softHyphen }
            }
            out.append(spans[spanIndex].replacingText(text))
            start = end
        }
    }

    /// The span character `index` came from, or the last.
    func span(containing index: Int) -> TextSpan? {
        spans.isEmpty ? nil : spans[spanIndex(containing: index)]
    }

    private func spanIndex(containing index: Int) -> Int {
        var low = 0
        var high = spanEnds.count - 1
        while low < high {
            let middle = (low + high) / 2
            if spanEnds[middle] > index { high = middle } else { low = middle + 1 }
        }
        return low
    }
}

/// A `Text`'s layouts, kept on its node from one frame to the next: read
/// once, and laid out again only at a width or under rules it was not laid
/// out by before. The measurer and the renderer ask here, so the rows one
/// counts are the ones the other draws.
final class TextLayouts {
    private let spans: [TextSpan]
    /// The text's width when it is one line drawn as it is written, else nil.
    private let lineWidth: Int?
    private lazy var prepared = PreparedText(spans)
    private var kept: [(width: Int, options: TextRowOptions, rows: TextRows)] = []

    /// A frame may ask for two — a stack measures its text at the width it
    /// was offered and draws it at the width it was given — and a view that
    /// alternates between two sizes for four.
    private static let keptLayouts = 4

    init(_ spans: [TextSpan]) {
        self.spans = spans
        lineWidth = TextRows.widthOfOneLine(spans, within: 0)
    }

    func rows(width: Int, options: TextRowOptions) -> TextRows {
        if let match = kept.first(where: { $0.width == width && $0.options == options }) { return match.rows }
        // Most text on a screen is a label that fits its row: one row
        // holding all of it, whatever the wrap mode, and nothing to prepare.
        let rows = if let lineWidth, width <= 0 || lineWidth <= width {
            TextRows(unbroken: spans, width: lineWidth, options: options)
        } else {
            TextRows(prepared, width: width, options: options)
        }
        if kept.count == Self.keptLayouts { kept.removeFirst() }
        kept.append((width, options, rows))
        return rows
    }
}
