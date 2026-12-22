import Testing
@testable import TerminalUI

/// A text's layouts are kept on its node between frames, and are what laying
/// it out afresh would give.
@MainActor
@Suite struct TextLayoutsTests {

    /// SplitMix64 (Steele, Lea and Flood, OOPSLA 2014): the same texts every run.
    private struct Generator: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var mixed = state
            mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
            mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
            return mixed ^ (mixed >> 31)
        }
    }

    private static let fragments = ["alpha", "a", "state-of-the-art", " ", " ", "  ", "\n", "\r\n", "終端機", "。",
                                    "👩‍👩‍👧", "e\u{301}", "inter\u{AD}national", "\u{200B}", "10\u{A0}km", "/usr/local",
                                    "—", "“q”", "\t", "supercalifragilistic"]

    private func draw(_ rows: TextRows) -> [String] {
        rows.rows.map { rows.spans(of: $0).map(\.text).joined() }
    }

    @Test func keptLayoutsAreWhatAFreshOneGives() {
        var random = Generator(state: 7)
        let wraps: [TextWrapMode] = [.wrap, .none, .truncate(.tail), .truncate(.middle), .truncate(.head)]
        for _ in 0..<400 {
            let spans = (0..<Int.random(in: 1...3, using: &random)).map { _ in
                TextSpan((0..<Int.random(in: 0...6, using: &random))
                    .map { _ in Self.fragments.randomElement(using: &random)! }.joined())
            }
            let layouts = TextLayouts(spans)
            for _ in 0..<8 {
                let width = Int.random(in: 0...24, using: &random)
                var options = TextRowOptions()
                options.wrap = wraps.randomElement(using: &random)!
                options.limits = TextLineLimits(maximum: Bool.random(using: &random) ? nil : 2)
                let kept = layouts.rows(width: width, options: options)
                let fresh = TextRows(spans, width: width, options: options)
                #expect(draw(kept) == draw(fresh) && kept.height == fresh.height, "\(spans.map(\.text)) at \(width)")
                for row in kept.rows {
                    // A lone character wider than the row is the one row
                    // that may pass the width.
                    let text = kept.spans(of: row).map(\.text).joined()
                    #expect(row.cells == text.displayWidth, "\(text.debugDescription) at \(width)")
                    #expect(width == 0 || row.cells <= width || text.filter { $0.displayWidth > 0 }.count == 1,
                            "\(text.debugDescription) at \(width)")
                }
            }
        }
    }

    /// Nothing but breaking whitespace, soft hyphens and a zero-width space
    /// alone on the last row goes missing.
    @Test func wrappingKeepsEveryOtherCharacter() {
        var random = Generator(state: 11)
        let unseen: Set<Character> = [LineBreaking.softHyphen, "-", "\u{200B}"]
        func solid(_ text: String) -> String {
            text.filter { !LineBreaking.isBreakingSpace($0) && !unseen.contains($0) }
        }
        for _ in 0..<120 {
            let text = (0..<8).map { _ in Self.fragments.randomElement(using: &random)! }.joined()
            for width in 1...16 {
                let rows = TextLayout.wrap([TextSpan(text)], width: width)
                #expect(solid(rows.flatMap { $0 }.map(\.text).joined()) == solid(text), "\(text) at \(width)")
            }
        }
    }

    @Test func aNodeDrawsItsNewTextAndRules() {
        let graph = AttributeGraph()
        func rows(_ view: some TerminalView, width: Int) -> [String] {
            var buffer = CellBuffer(width: width, height: 3)
            let rect = Rect(x: 0, y: 0, width: width, height: 3)
            GraphContext.$currentEnvironment.withValue(EnvironmentValues()) {
                graph.update(from: view)
                Layout.measureAndPlace(graph: graph.root!, in: rect)
                GraphRenderer.render(graph.root!, into: &buffer, context: RenderContext(rect: rect))
            }
            return buffer.rowTexts
        }
        #expect(rows(Text("alpha beta gamma").lineLimit(3), width: 6) == ["alpha", "beta", "gamma"])
        #expect(rows(Text("alpha beta gamma").lineLimit(3), width: 11) == ["alpha beta", "gamma", ""])
        #expect(rows(Text("alpha beta gamma").lineLimit(1), width: 11) == ["alpha beta…", "", ""])
        #expect(rows(Text("delta beta gamma").lineLimit(1), width: 11) == ["delta beta…", "", ""])
        #expect(rows(Text("delta beta gamma").lineLimit(3), width: 6) == ["delta", "beta", "gamma"])
    }

    @Test func anUnchangedTextIsReadOnce() {
        let spans = [TextSpan("alpha beta gamma")]
        let node = AttributeNode(id: .root, kind: .primitive(.text(spans)))
        func text(_ width: Int) -> PreparedText? {
            node.textRows(spans, width: width, options: TextRowOptions()).text
        }
        let first = text(6)
        #expect(first != nil)
        #expect(text(6) === first && text(9) === first)
        node.kind = .primitive(.text(spans))
        #expect(text(6) !== first)
    }
}
