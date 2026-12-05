import Synchronization
import Testing
@testable import TerminalUI

// SwiftUI's `AnyView`: a view of any type, behind one type. The type it
// wraps is its identity, as an `if`'s branch is: while it stays the same the
// view is updated in place and keeps its state; when it changes, the old
// view leaves — its `onDisappear` first — and the new one is built afresh.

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
            .onDisappear { log.append("disappear other") }
    }
}

/// A button that counts its presses in its own state.
private struct Counter: TerminalView {
    let name: String
    @TerminalState private var count = 0
    var body: some TerminalView {
        Button("\(name) \(count)") { count += 1 }
    }
}

/// What a test's screen shows, changed between frames.
@MainActor
private final class Model {
    var name = "a"
    var padded = false
    var items: [String] = []
}

/// Lays out and draws a frame as the runtime does, one string per line with
/// its trailing blanks dropped.
@MainActor
private func render(_ graph: AttributeGraph, width: Int = 20, height: Int = 3) -> [String] {
    var buffer = CellBuffer(width: width, height: height)
    if let root = graph.root {
        let rect = Rect(x: 0, y: 0, width: width, height: height)
        Layout.measureAndPlace(graph: root, in: rect)
        GraphRenderer.render(root, into: &buffer, context: RenderContext(rect: rect))
    }
    return buffer.rowTexts
}

private extension KeyScreen {
    func shows(_ text: String) -> Bool { rows.contains { $0.contains(text) } }
}

@Suite("AnyView erases a view's type")
@MainActor
struct AnyViewTests {

    @Test("A view of another type replaces the old one, which disappears before the new one appears")
    func anotherTypeReplacesTheView() {
        let log = Log()
        let graph = AttributeGraph()
        graph.update(from: VStack { AnyView(Announced(name: "first", log: log)) })
        #expect(render(graph).first == "first")
        let changed = graph.update(from: VStack { AnyView(AlsoAnnounced(log: log)) })
        #expect(changed)
        #expect(render(graph).first == "other")
        #expect(log.entries == ["appear first", "disappear first", "appear other"])
    }

    @Test("A view of the same type is updated in place, with no lifecycle events")
    func theSameTypeIsUpdatedInPlace() {
        let log = Log()
        let graph = AttributeGraph()
        graph.update(from: VStack { AnyView(Announced(name: "first", log: log)) })
        let wrapped = graph.root?.children.first?.children.first
        graph.update(from: VStack { AnyView(Announced(name: "second", log: log)) })
        #expect(graph.root?.children.first?.children.first === wrapped)
        #expect(render(graph).first == "second")
        #expect(log.entries == ["appear first"])
    }

    @Test("init(erasing:) wraps a view as init(_:) does")
    func erasingIsTheSameWrapper() {
        let graph = AttributeGraph()
        graph.update(from: VStack { AnyView(erasing: Text("erased")) })
        #expect(render(graph).first == "erased")
    }

    @Test("A wrapped view of the same type keeps its state; another type starts afresh")
    func stateFollowsTheType() {
        let model = Model()
        let screen = KeyScreen {
            VStack {
                model.padded ? AnyView(Counter(name: model.name).padding(0)) : AnyView(Counter(name: model.name))
            }
        }
        screen.tab()
        screen.press(.enter)
        #expect(screen.shows("a 1"), "\(screen.rows)")
        model.name = "b"
        screen.frame()
        #expect(screen.shows("b 1"), "the same type keeps its count: \(screen.rows)")
        model.padded = true
        screen.frame()
        #expect(screen.shows("b 0"), "another type starts afresh: \(screen.rows)")
    }

    @Test("An AnyView inside another keeps its view's state")
    func nestedErasersKeepState() {
        let model = Model()
        let screen = KeyScreen { AnyView(AnyView(Counter(name: model.name))) }
        screen.tab()
        screen.press(.enter)
        screen.press(.enter)
        model.name = "b"
        screen.frame()
        #expect(screen.shows("b 2"), "\(screen.rows)")
    }

    @Test("An inner AnyView that changes type replaces only its own view")
    func anInnerChangeLeavesTheOuterContent() {
        let model = Model()
        let screen = KeyScreen {
            AnyView(VStack {
                Counter(name: "kept")
                model.padded ? AnyView(Text("inner text")) : AnyView(Counter(name: "inner"))
            })
        }
        screen.tab()
        screen.press(.enter)
        #expect(screen.shows("kept 1"), "\(screen.rows)")
        model.padded = true
        screen.frame()
        #expect(screen.shows("kept 1") && screen.shows("inner text"), "\(screen.rows)")
        model.padded = false
        screen.frame()
        #expect(screen.shows("kept 1") && screen.shows("inner 0"), "\(screen.rows)")
    }

    @Test("ForEach rows of different types each keep their state by id")
    func forEachRowsOfMixedTypes() {
        let model = Model()
        model.items = ["c1", "c2"]
        let screen = KeyScreen {
            VStack {
                ForEach(model.items, id: \.self) { item in
                    item.hasPrefix("t") ? AnyView(Text("text \(item)")) : AnyView(Counter(name: item))
                }
            }
        }
        screen.tab(2)
        screen.press(.enter)
        #expect(screen.shows("c1 0") && screen.shows("c2 1"), "\(screen.rows)")
        model.items = ["t0", "c1", "c2"]
        screen.frame()
        #expect(screen.rows.first == "text t0", "\(screen.rows)")
        #expect(screen.shows("c1 0") && screen.shows("c2 1"), "rows keep their state by id: \(screen.rows)")
    }

    @Test("A list sees through an AnyView: its rows, and the tags on them")
    func listRowsSeeThroughTheEraser() {
        @MainActor final class Selection {
            var value: String?
            var binding: Binding<String?> { Binding(get: { self.value }, set: { self.value = $0 }) }
        }
        let selection = Selection()
        let screen = KeyScreen {
            List(selection: selection.binding) {
                AnyView(Text("apple").tag("apple"))
                AnyView(ForEach(["pear", "plum"], id: \.self) { Text($0) })
            }
        }
        screen.tab()
        screen.press(.down)
        #expect(selection.value == "apple")
        screen.press(.down)
        #expect(selection.value == "pear", "a ForEach behind the eraser gives a row per element")
        screen.press(.down)
        #expect(selection.value == "plum")
    }
}
