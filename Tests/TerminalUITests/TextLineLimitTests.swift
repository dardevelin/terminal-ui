import Testing
@testable import TerminalUI

// SwiftUI's Text wraps, and three environment values shape the result:
// `lineLimit` caps the rows (the last one shown ends in an ellipsis when
// text was cut), `truncationMode` says where that ellipsis goes, and
// `multilineTextAlignment` aligns each row within the text's width.
//
// The measurer and the renderer must agree on every one of them: a height
// measured from one line breaker and drawn by another clipped a message's
// last line once already.

@MainActor
@Suite struct TextLineLimitTests {

    /// The rows as drawn, the right half of a wide glyph skipped so a row
    /// reads as the string it shows, trailing blanks dropped.
    private func rows(_ view: some TerminalView, width: Int, height: Int) -> [String] {
        let buffer = renderedBuffer(view, width: width, height: height)
        return (0..<height).map { y in
            var line = ""
            for x in 0..<width where !buffer[x, y].isContinuation {
                line.append(buffer[x, y].character)
            }
            while line.hasSuffix(" ") { line.removeLast() }
            return line
        }
    }

    private func height(_ view: some TerminalView, width: Int) -> Int {
        let graph = AttributeGraph()
        return GraphContext.$currentEnvironment.withValue(EnvironmentValues()) {
            graph.update(from: view)
            return GraphMeasurer.measureHeight(graph.root!, proposedWidth: width)
        }
    }

    private let sentence = "alpha beta gamma delta"

    // MARK: - The environment

    @Test func theDefaultsAreSwiftUIs() {
        let environment = EnvironmentValues()
        #expect(environment.lineLimit == nil)
        #expect(environment.truncationMode == .tail)
        #expect(environment.multilineTextAlignment == .leading)
    }

    @Test func aLineLimitOnAStackReachesEveryTextInIt() {
        let view = VStack {
            Text(sentence)
            Text("one two three four five")
        }.lineLimit(1)
        #expect(rows(view, width: 10, height: 3) == ["alpha bet…", "one two t…", ""])
        #expect(height(view, width: 10) == 2)
    }

    @Test func theInnermostLineLimitWins() {
        let view = VStack {
            Text(sentence).lineLimit(nil)
            Text(sentence)
        }.lineLimit(1)
        #expect(height(view, width: 10) == 3 + 1)
    }

    // MARK: - Measurement

    @Test func withoutALimitTheTextTakesEveryRow() {
        #expect(height(Text(sentence), width: 10) == 3)
    }

    @Test func aLimitCapsTheMeasuredHeight() {
        #expect(height(Text(sentence).lineLimit(2), width: 10) == 2)
        #expect(height(Text(sentence).lineLimit(5), width: 10) == 3)
        #expect(height(Text("a\nb\nc\nd").lineLimit(2), width: 10) == 2)
    }

    @Test func reservingSpaceHoldsTheHeightWhateverTheText() {
        #expect(height(Text("short").lineLimit(3, reservesSpace: true), width: 10) == 3)
        #expect(height(Text(sentence).lineLimit(2, reservesSpace: true), width: 10) == 2)
        #expect(height(Text("short").lineLimit(3, reservesSpace: false), width: 10) == 1)
    }

    @Test func aRangeReservesItsLowerBoundAndCapsAtItsUpper() {
        #expect(height(Text("short").lineLimit(2...4), width: 10) == 2)
        #expect(height(Text(sentence).lineLimit(1...2), width: 10) == 2)
        #expect(height(Text("short").lineLimit(2...), width: 10) == 2)
        #expect(height(Text(sentence).lineLimit(2...), width: 10) == 3)
        #expect(height(Text(sentence).lineLimit(...2), width: 10) == 2)
        #expect(height(Text("short").lineLimit(...2), width: 10) == 1)
    }

    /// The drift this guards: whatever the limits and the width, the height
    /// measured is the number of rows drawn.
    @Test func theMeasuredHeightIsTheRowsDrawn() {
        let text = "the quick brown fox jumps over the lazy dog\nand then some"
        for width in 4...24 {
            for limit in [nil, 1, 2, 3] as [Int?] {
                for mode in TextTruncationEdge.allCases {
                    let view = Text(text).lineLimit(limit).truncationMode(mode)
                    let drawn = rows(view, width: width, height: 20).filter { !$0.isEmpty }.count
                    #expect(height(view, width: width) == drawn,
                            "width \(width), limit \(String(describing: limit)), \(mode)")
                }
            }
        }
    }

    // MARK: - Where the ellipsis goes

    @Test func tailTruncationEndsTheLastRowShownWithTheEllipsis() {
        #expect(rows(Text(sentence).lineLimit(2), width: 10, height: 3)
                == ["alpha beta", "gamma del…", ""])
    }

    @Test func headTruncationKeepsTheEndAndOpensTheFirstRowWithTheEllipsis() {
        #expect(rows(Text(sentence).lineLimit(2).truncationMode(.head), width: 10, height: 3)
                == ["…eta gamma", "delta", ""])
    }

    @Test func middleTruncationKeepsBothEnds() {
        #expect(rows(Text(sentence).lineLimit(1).truncationMode(.middle), width: 10, height: 2)
                == ["alpha…elta", ""])
        #expect(rows(Text("a\nb\nc\nd\ne").lineLimit(3).truncationMode(.middle), width: 10, height: 4)
                == ["a", "b…d", "e", ""])
    }

    @Test func aLineCutAtANewlineStillShowsTheCut() {
        #expect(rows(Text("a\nb\nc").lineLimit(2), width: 10, height: 3) == ["a", "b…", ""])
    }

    @Test func textThatFitsItsLimitIsUntouched() {
        #expect(rows(Text(sentence).lineLimit(3), width: 10, height: 3)
                == ["alpha beta", "gamma", "delta"])
    }

    @Test func whitespaceAgainstTheEllipsisIsDropped() {
        #expect(rows(Text("ends in an ellipsis").lineLimit(1), width: 12, height: 1) == ["ends in an…"])
        #expect(rows(Text("cut here then").lineLimit(1).truncationMode(.head), width: 6, height: 1)
                == ["…then"])
    }

    // MARK: - Wide characters and combining marks

    @Test func theEllipsisNeverSplitsAWideCharacter() {
        // Eight ideographs, two cells each: seven cells leave six for the
        // text, and eight leave seven — still three ideographs, never three
        // and a half.
        let text = Text("日本語のテキスト").lineLimit(1)
        #expect(rows(text, width: 7, height: 1) == ["日本語…"])
        #expect(rows(text, width: 8, height: 1) == ["日本語…"])
        #expect(rows(text.truncationMode(.head), width: 8, height: 1) == ["…キスト"])
    }

    @Test func aMarkInASpanOfItsOwnStaysWithItsBase() {
        // The mark arrives as a character of its own; cut after its base it
        // still draws on the base.
        let tail = Text(spans: [TextSpan("cafe"), TextSpan("\u{301}s and bars")]).lineLimit(1)
        let buffer = renderedBuffer(tail, width: 6, height: 1)
        #expect(buffer[3, 0].character == "\u{E9}")
        #expect(buffer[5, 0].character == "…")

        // Cut before its base, it goes with the base, not onto the ellipsis.
        let head = Text(spans: [TextSpan("cafe"), TextSpan("\u{301} noir")])
            .lineLimit(1).truncationMode(.head)
        let headBuffer = renderedBuffer(head, width: 6, height: 1)
        #expect(headBuffer[0, 0].character == "…")
        #expect(rows(head, width: 6, height: 1) == ["…noir"])
    }

    // MARK: - Styled spans

    @Test func eachRunKeepsItsStyleAcrossTheCut() {
        let view = Text(spans: [TextSpan("alpha ", foreground: .red),
                                TextSpan("beta gamma", foreground: .green)])
            .lineLimit(1)
        let buffer = renderedBuffer(view, width: 10, height: 1)
        #expect(rows(view, width: 10, height: 1) == ["alpha bet…"])
        #expect(buffer[0, 0].style.foreground == .red)
        #expect(buffer[6, 0].style.foreground == .green)
        // The ellipsis interrupts the green run, so it is green.
        #expect(buffer[9, 0].style.foreground == .green)
    }

    @Test func styledAndPlainTextCutAlike() {
        let plain = rows(Text(sentence).lineLimit(2).truncationMode(.middle), width: 10, height: 2)
        let styled = rows(Text(spans: [TextSpan("alpha ", bold: true), TextSpan("beta gamma delta")])
            .lineLimit(2).truncationMode(.middle), width: 10, height: 2)
        #expect(plain == styled)
    }

    // MARK: - Alignment

    @Test func centredRowsCentreAmongThemselves() {
        let view = Text("alpha beta gamma").multilineTextAlignment(.center)
        #expect(rows(view, width: 12, height: 2) == ["alpha beta", "  gamma"])
    }

    @Test func trailingRowsEndWithTheWidestRow() {
        let view = Text("alpha beta gamma").multilineTextAlignment(.trailing)
        #expect(rows(view, width: 12, height: 2) == ["alpha beta", "     gamma"])
    }

    /// As in SwiftUI: a one-row label is its own widest row, so it stays at
    /// the leading edge of the wide stack that filled it out.
    @Test func aSingleRowStaysWhereItsStackPutsIt() {
        let view = VStack {
            Text("ab")
            Text(spans: [TextSpan("cd", foreground: .red)])
        }.multilineTextAlignment(.center).frame(width: 20)
        #expect(rows(view, width: 20, height: 2) == ["ab", "cd"])
    }

    @Test func alignmentReachesTheTextsOfAStack() {
        let view = VStack {
            Text("alpha beta gamma")
            Text("ab")
        }.multilineTextAlignment(.trailing).frame(width: 12)
        #expect(rows(view, width: 12, height: 3) == ["alpha beta", "     gamma", "ab"])
    }

    @Test func aWideCharacterIsAlignedByItsCells() {
        // "日本" is four cells and "語" two, so trailing leaves two before it.
        let view = Text("日本 語").multilineTextAlignment(.trailing)
        let buffer = renderedBuffer(view, width: 5, height: 2)
        #expect(buffer[0, 0].character == "日")
        #expect(buffer[2, 1].character == "語")
    }

    @Test func aTruncatedRowIsAlignedToo() {
        let view = Text("abcdefgh").lineLimit(2).multilineTextAlignment(.trailing)
        #expect(rows(view, width: 6, height: 2) == ["abcdef", "    gh"])
        let cut = Text("abcde\nf\ng").lineLimit(2).multilineTextAlignment(.center)
        #expect(rows(cut, width: 8, height: 2) == ["abcde", " f…"])
    }

    /// The cells beside an aligned row's glyphs, and reserved rows below the
    /// text, are the text's own: drawn in its style, as the glyphs are.
    @Test func theCellsBesideARowAreDrawnInTheTextsStyle() {
        let view = Text("alpha beta gamma").lineLimit(3, reservesSpace: true).multilineTextAlignment(.trailing)
            .foreground(.red).background(.blue)
        let buffer = renderedBuffer(view, width: 12, height: 3)
        for (x, y) in [(0, 1), (11, 0), (11, 1), (0, 2), (11, 2)] {
            #expect(buffer[x, y].style.background == .blue, "cell (\(x), \(y))")
        }
    }
}
