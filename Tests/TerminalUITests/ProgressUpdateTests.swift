import Testing
@testable import TerminalUI

// A progress bar and a spinner are primitives updated in place. Their node
// once took a new view's properties only when the value or the frame moved,
// so a label, a glyph or a style changed alone kept the first view's.

@MainActor
private func drawn(_ graph: AttributeGraph, width: Int = 12) -> String {
    let rect = Rect(x: 0, y: 0, width: width, height: 1)
    var buffer = CellBuffer(width: rect.width, height: rect.height)
    GraphContext.$currentEnvironment.withValue(EnvironmentValues()) {
        Layout.measureAndPlace(graph: graph.root!, in: rect)
        GraphRenderer.render(graph.root!, into: &buffer, context: RenderContext(rect: rect))
    }
    return buffer.rowTexts[0]
}

@MainActor
private func show(_ view: some TerminalView, in graph: AttributeGraph) {
    GraphContext.$currentEnvironment.withValue(EnvironmentValues()) { _ = graph.update(from: view) }
}

@Suite("A progress bar or spinner updated in place takes every property")
@MainActor
struct ProgressUpdateTests {

    @Test func aProgressBarsNewLabelIsDrawn() {
        let graph = AttributeGraph()
        show(ProgressBar(value: 0.5, label: "Copy"), in: graph)
        #expect(drawn(graph).hasPrefix("Copy"))

        show(ProgressBar(value: 0.5, label: "Sync"), in: graph)
        #expect(drawn(graph).hasPrefix("Sync"))
    }

    @Test func aProgressBarsNewGlyphsAreDrawn() {
        let graph = AttributeGraph()
        show(ProgressBar(value: 0.5), in: graph)
        #expect(drawn(graph).contains("█"))

        show(ProgressBar(value: 0.5, filled: "#", empty: "-"), in: graph)
        let row = drawn(graph)
        #expect(row.contains("#") && row.contains("-"))
        #expect(!row.contains("█") && !row.contains("░"))
    }

    @Test func aSpinnersNewStyleIsDrawn() {
        let graph = AttributeGraph()
        show(Spinner(frame: 0, style: .dots), in: graph)
        #expect(drawn(graph) == Spinner(frame: 0, style: .dots).text)

        show(Spinner(frame: 0, style: .line), in: graph)
        #expect(drawn(graph) == Spinner(frame: 0, style: .line).text)
    }
}
