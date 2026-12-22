import Foundation
import Testing
@testable import TerminalUI

@Suite struct LineBreakingTests {

    /// Every case of Unicode's own LineBreakTest.txt: `÷` where a line may
    /// break and `×` where it may not, between code points in hexadecimal.
    @Test func unicodesOwnCasesBreakWhereItSays() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Fixtures/LineBreakTest-17.0.0.txt")
        var cases = 0
        var failures: [String] = []
        for line in try String(contentsOf: file, encoding: .utf8).split(separator: "\n") where !line.hasPrefix("#") {
            cases += 1
            var scalars: [Unicode.Scalar] = []
            var expected: [Int] = []
            for field in line.split(whereSeparator: \.isWhitespace) {
                switch field {
                case "×": continue
                case "÷": expected.append(scalars.count)
                default: scalars.append(try #require(UInt32(field, radix: 16).flatMap(Unicode.Scalar.init)))
                }
            }
            // The break at the text's end (LB3) is every case's last.
            #expect(expected.removeLast() == scalars.count)
            if LineBreaking.opportunities(in: scalars) != expected { failures.append(String(line)) }
        }
        #expect(cases == 19338)
        #expect(failures.isEmpty, "\(failures.count) of \(cases), first \(failures.prefix(8))")
    }
}

/// Where a `Text` and an editor break a line: at whitespace, and inside a
/// run of anything else where UAX #14 allows it.
@Suite struct RowBreakingTests {

    private func rows(_ text: String, _ width: Int) -> [String] {
        TextLayout.wrap([TextSpan(text)], width: width).map { $0.map(\.text).joined() }
    }

    struct Broken: Sendable {
        let text: String, width: Int, rows: [String]
        init(_ text: String, _ width: Int, _ rows: [String]) {
            (self.text, self.width, self.rows) = (text, width, rows)
        }
    }

    private static let broken: [Broken] = [
        Broken("a state-of-the-art thing", 12, ["a state-of-", "the-art", "thing"]),
        Broken("word—another word", 9, ["word—", "another", "word"]),
        Broken("see Sources/TerminalUI/Layout", 20, ["see Sources/", "TerminalUI/Layout"]),
        Broken("Read 終端機使用者 now", 14, ["Read 終端機使", "用者 now"]),
        Broken("終端機使用者。介面", 12, ["終端機使用", "者。介面"]),
        Broken("about 10\u{A0}km away", 9, ["about", "10\u{A0}km", "away"]),
        Broken("costs $1,234.50 today", 12, ["costs", "$1,234.50", "today"]),
        Broken("on 2026-12-22 at noon", 10, ["on", "2026-12-22", "at noon"]),
        // A space is a break whatever follows, though UAX #14 holds a
        // slash or a full stop to the word before it.
        Broken("open /usr/local", 11, ["open /usr/", "local"]),
        Broken("ignore .build", 9, ["ignore", ".build"]),
        // An option keeps its dashes.
        Broken("swift test --filter", 13, ["swift test", "--filter"]),
        Broken("git log --no-merges", 13, ["git log --no-", "merges"]),
        // Nor does a path leave its root behind.
        Broken("open /usr/local", 6, ["open", "/usr/", "local"]),
    ]

    @Test(arguments: broken)
    func aRowBreaksWhereAReaderWould(_ broken: Broken) {
        #expect(rows(broken.text, broken.width) == broken.rows)
        // An editor's rows keep the space they end at when it fits.
        let edited = TextLayout.wrapWords(broken.text, width: broken.width)
            .map { $0.last == " " ? String($0.dropLast()) : $0 }
        #expect(edited == broken.rows)
    }

    @Test func aZeroWidthSpaceIsABreak() {
        #expect(rows("alpha\u{200B}beta gamma", 7) == ["alpha\u{200B}", "beta", "gamma"])
    }

    /// U+00AD shows only where the row breaks at it, as a hyphen the row
    /// has room for.
    @Test func aSoftHyphenShowsOnlyWhereTheRowBreaks() {
        #expect(rows("inter\u{AD}national", 8) == ["inter-", "national"])
        #expect(rows("inter\u{AD}national", 13) == ["international"])
        #expect(rows("a inter\u{AD}national", 7) == ["a", "inter-", "nationa", "l"], "a inter- is eight cells")
        #expect(rows("one inter\u{AD}nat", 8) == ["one", "internat"])
    }

    @MainActor @Test func aSoftHyphenIsDrawnAndMeasuredAsItBreaks() {
        #expect(renderedBuffer(Text("inter\u{AD}national"), width: 13, height: 1).rowTexts == ["international"])
        #expect(renderedBuffer(Text("inter\u{AD}national"), width: 8, height: 2).rowTexts == ["inter-", "national"])
        let graph = AttributeGraph()
        GraphContext.$currentEnvironment.withValue(EnvironmentValues()) {
            graph.update(from: Text("inter\u{AD}national"))
        }
        #expect(GraphMeasurer.measureWidth(graph.root!) == 13)
        #expect(GraphMeasurer.measureHeight(graph.root!, proposedWidth: 13) == 1)
        #expect(GraphMeasurer.measureHeight(graph.root!, proposedWidth: 8) == 2)
    }

    /// The hyphen a break shows is in its word's style.
    @Test func aBrokenSoftHyphenKeepsItsWordsStyle() {
        let wrapped = TextLayout.wrap([TextSpan("inter\u{AD}national", foreground: .red)], width: 8)
        #expect(wrapped[0].allSatisfy { $0.foreground == .red })
    }
}
