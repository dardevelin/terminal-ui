import Observation
import Testing
@testable import TerminalUI

// `update(from:)` and `drain()` answer whether the frame should be drawn, not
// whether it will differ. What a frame shows can change with no primitive
// value changing — a modifier's colour, a padding, a value read from the
// environment — and whether it did is known only once it is drawn, which
// the compositor compares cell by cell. These updates once reported "no
// change" while their frame did change.

private struct ArrowsColour: TerminalView {
    @TerminalEnvironment(\.allowArrowFocusNavigation) var arrows
    var body: some TerminalView { Text("x").foreground(arrows ? .blue : .red) }
}

@Observable
private final class Counter {
    var value = 0
}

private struct ReadsButShowsTheSame: TerminalView {
    let counter: Counter
    var body: some TerminalView {
        let _ = counter.value
        return Text("x")
    }
}

@MainActor
private func draw(_ graph: AttributeGraph) -> CellBuffer {
    let rect = Rect(x: 0, y: 0, width: 4, height: 3)
    var buffer = CellBuffer(width: rect.width, height: rect.height)
    GraphContext.$currentEnvironment.withValue(EnvironmentValues()) {
        Layout.measureAndPlace(graph: graph.root!, in: rect)
        GraphRenderer.render(graph.root!, into: &buffer, context: RenderContext(rect: rect))
    }
    return buffer
}

@MainActor
private func update(_ graph: AttributeGraph, _ view: some TerminalView) -> Bool {
    GraphContext.$currentEnvironment.withValue(EnvironmentValues()) { graph.update(from: view) }
}

@Suite("The graph asks for a frame; the compositor decides what changed")
@MainActor
struct GraphRenderRequestTests {

    @Test func anUpdateThatChangesOnlyAForegroundAsksForAFrame() {
        let graph = AttributeGraph()
        _ = update(graph, Text("x").foreground(.red))
        #expect(draw(graph)[0, 0].style.foreground == .red)

        #expect(update(graph, Text("x").foreground(.blue)))
        #expect(draw(graph)[0, 0].style.foreground == .blue)
    }

    @Test func anUpdateThatChangesOnlyAPaddingAsksForAFrame() {
        let graph = AttributeGraph()
        _ = update(graph, Text("x").padding(0))
        #expect(draw(graph)[0, 0].character == "x")

        #expect(update(graph, Text("x").padding(1)))
        let buffer = draw(graph)
        #expect(buffer[0, 0].character == " ")
        #expect(buffer[1, 1].character == "x")
    }

    @Test func anUpdateThatChangesOnlyTheEnvironmentAsksForAFrame() {
        let graph = AttributeGraph()
        _ = update(graph, ArrowsColour().environment(\.allowArrowFocusNavigation, false))
        #expect(draw(graph)[0, 0].style.foreground == .red)

        #expect(update(graph, ArrowsColour().environment(\.allowArrowFocusNavigation, true)))
        #expect(draw(graph)[0, 0].style.foreground == .blue)
    }

    @Test func aDrainOfABodyThatShowsTheSameStillAsksForAFrame() {
        let graph = AttributeGraph()
        let counter = Counter()
        _ = update(graph, ReadsButShowsTheSame(counter: counter))
        #expect(!graph.drain(), "nothing is due")

        counter.value = 1
        #expect(graph.drain())
        #expect(draw(graph)[0, 0].character == "x")
        #expect(!graph.drain(), "the drain left nothing due")
    }
}
