import Synchronization
import Testing
@testable import TerminalUI

// A child whose view type changes is rebuilt, but the root was updated in
// place whatever came: a composite root followed by the same view with a
// modifier on it, or by another composite, kept drawing the first tree.

private struct Greeting: TerminalView {
    var body: some TerminalView { Text("hello") }
}

private struct Farewell: TerminalView {
    var body: some TerminalView { Text("goodbye") }
}

private final class Log: Sendable {
    private let lines = Mutex<[String]>([])
    var entries: [String] { lines.withLock { $0 } }
    func append(_ line: String) { lines.withLock { $0.append(line) } }
}

private struct Announced: TerminalView {
    let name: String
    let log: Log
    var body: some TerminalView {
        Text(name)
            .onAppear { log.append("appear \(name)") }
            .onDisappear { log.append("disappear \(name)") }
    }
}

private struct AlsoAnnounced: TerminalView {
    let log: Log
    var body: some TerminalView {
        Text("other")
            .onAppear { log.append("appear other") }
    }
}

/// Lays out and draws a frame as the runtime does, one string per line with
/// its trailing blanks dropped.
@MainActor
private func render(_ graph: AttributeGraph, width: Int = 20, height: Int = 2) -> [String] {
    var buffer = CellBuffer(width: width, height: height)
    if let root = graph.root {
        let rect = Rect(x: 0, y: 0, width: width, height: height)
        Layout.measureAndPlace(graph: root, in: rect)
        GraphRenderer.render(root, into: &buffer, context: RenderContext(rect: rect))
    }
    return buffer.rowTexts
}

@Suite("A root of another type is rebuilt")
@MainActor
struct RootTypeChangeTests {

    @Test("A composite root followed by the same view, modified, draws the new tree")
    func aModifiedRootReplacesAComposite() {
        let graph = AttributeGraph()
        graph.update(from: Greeting())
        #expect(render(graph).first == "hello")
        let changed = graph.update(from: VStack { Text("framed") }.padding(0))
        #expect(changed)
        #expect(render(graph).first == "framed")
    }

    @Test("A composite root followed by another composite draws the new one")
    func anotherCompositeReplacesTheRoot() {
        let graph = AttributeGraph()
        graph.update(from: Greeting())
        graph.update(from: Farewell())
        #expect(render(graph).first == "goodbye")
    }

    @Test("The outgoing root disappears before the incoming one appears")
    func theOutgoingRootDisappearsFirst() {
        let log = Log()
        let graph = AttributeGraph()
        graph.update(from: Announced(name: "first", log: log))
        graph.update(from: AlsoAnnounced(log: log))
        #expect(log.entries == ["appear first", "disappear first", "appear other"])
    }

    @Test("A root of the same type is updated in place")
    func aRootOfTheSameTypeKeepsItsNode() {
        let log = Log()
        let graph = AttributeGraph()
        graph.update(from: Announced(name: "first", log: log))
        let root = graph.root
        graph.update(from: Announced(name: "second", log: log))
        #expect(graph.root === root)
        #expect(render(graph).first == "second")
        #expect(log.entries == ["appear first"])
    }
}
