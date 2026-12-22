import Observation
import Testing
@testable import TerminalUI

// State read outside a body — in a reader's closure, by a split of its own
// tree — belonged to no body's tracking, so a change to it drew nothing until
// something else did. And a view value put in two places had one location
// for its state, which the second place took from the first.

@Observable private final class Model { var name = "before" }

private struct Counter: TerminalView {
    @TerminalState private var count = 0
    @TerminalEnvironment(\.isEnabled) private var isEnabled
    var body: some TerminalView {
        Text("\(count)").focusable().onKeyPress { _ in
            count += isEnabled ? 1 : 100
            return .handled
        }
    }
}

private struct Pair: TerminalView {
    let counter = Counter()
    var body: some TerminalView { VStack { counter; counter } }
}

private struct FocusPair: TerminalView {
    struct Field: TerminalView {
        @TerminalFocusState private var isFocused: Bool
        var body: some TerminalView {
            Text(isFocused ? "focused" : "-").focusable().focused($isFocused)
        }
    }
    let field = Field()
    var body: some TerminalView { VStack { field; field } }
}

private struct Holder: TerminalView {
    @TerminalState private var model: Model
    init(model: Model) { _model = TerminalState(wrappedValue: model) }
    var body: some TerminalView { Text(model.name) }
}

private struct Reading<Content: TerminalView>: TerminalView {
    let content: Content
    var body: some TerminalView { content }
}

@Suite("State is observed where it is read")
@MainActor
struct ObservedWhereItIsReadTests {

    // MARK: One value, two places

    @Test func aViewValuePlacedTwiceHasStateOfItsOwnInEach() {
        let screen = KeyScreen { Pair() }
        screen.tab()
        screen.press(.enter)
        #expect(Array(screen.rows.prefix(2)) == ["1", "0"])
        screen.tab()
        screen.press(.enter)
        screen.press(.enter)
        #expect(Array(screen.rows.prefix(2)) == ["1", "2"])
    }

    @Test func eachPlaceReadsItsOwnEnvironment() {
        let counter = Counter()
        let screen = KeyScreen { VStack { counter; counter.transformEnvironment(\.isEnabled) { $0 = true } } }
        screen.tab()
        screen.press(.enter)
        #expect(screen.rows[0] == "1")
    }

    @Test func aViewValuePlacedTwiceHasFocusStateOfItsOwnInEach() {
        let screen = KeyScreen { FocusPair() }
        screen.tab()
        screen.frame()
        #expect(screen.rows.prefix(2).filter { $0 == "focused" }.count == 1)
    }

    /// The second place's copy of the view is made by hand, reference by
    /// reference: everything it holds goes when the graph does.
    @Test func aCopyForAnotherPlaceIsReleased() {
        weak var held: Model?
        do {
            let model = Model()
            held = model
            let holder = Holder(model: model)
            let graph = AttributeGraph()
            for _ in 0..<3 { graph.update(from: VStack { holder; holder; holder }) }
            #expect(drawn(graph).prefix(3) == ["before", "before", "before"])
        }
        #expect(held == nil)
    }

    // MARK: Readers

    /// A drain alone, as the runtime runs when no root state changed.
    private func rowsAfterChange<V: TerminalView>(to model: Model, in view: V) -> [String] {
        let graph = AttributeGraph()
        graph.update(from: view)
        _ = drawn(graph)
        _ = drawn(graph)
        model.name = "after"
        #expect(graph.drain())
        return drawn(graph)
    }

    @Test func aGeometryReadersClosureIsWatched() {
        let model = Model()
        #expect(rowsAfterChange(to: model, in: GeometryReader { _ in Text(model.name) })[0] == "after")
        let inner = Model()
        #expect(rowsAfterChange(to: inner, in: Reading(content: GeometryReader { _ in Text(inner.name) }))[0] == "after")
    }

    @Test func aWidthReadersClosureIsWatched() {
        let model = Model()
        #expect(rowsAfterChange(to: model, in: VStack { WidthReader { _ in Text(model.name) } })[0] == "after")
    }

    /// Rows that read the model, in a reader no body holds.
    @Test func rowsInAReaderAreWatched() {
        let model = Model()
        let view = GeometryReader { _ in ForEach([0, 1], id: \.self) { _ in Text(model.name) } }
        #expect(rowsAfterChange(to: model, in: view).prefix(2) == ["after", "after"])
    }

    /// A reader is built on every pass; watching on each would keep a watch
    /// for every frame drawn while the model held still.
    @Test func aReaderIsWatchedOncePerSize() {
        let model = Model()
        let graph = AttributeGraph()
        graph.update(from: GeometryReader { _ in Text(model.name) })
        for _ in 0..<50 { _ = drawn(graph) }
        #expect(graph.root?.readerWatch?.sizes.count ?? 0 <= 2)
        model.name = "after"
        #expect(graph.drain())
        #expect(!graph.drain())
    }

    /// A key after the one that presents goes to the dialog, so the dialog
    /// is there as soon as the graph is brought up to date.
    @Test func aDrainPresentsWhatAReadersClosurePresents() {
        let model = Model()
        let graph = AttributeGraph()
        graph.update(from: GeometryReader { _ in
            Text("base").modal(isPresented: model.name == "after") { Text("dialog").focusable() }
        })
        _ = drawn(graph)
        model.name = "after"
        #expect(graph.dueBodiesHoldPresentations)
        graph.drain()
        #expect(Presentations(in: graph.root!).topmost != nil)
    }

    // MARK: Splits

    @Test func aSplitWatchesItsTree() {
        let state = SplitState(root: .split(axis: .horizontal,
                                            children: [.leaf(Text("left")), .leaf(Text("right"))],
                                            ratios: [0.5, 0.5]))
        for view in [Reading(content: AnyView(SplitView(state: state))), Reading(content: AnyView(VStack { SplitView(state: state) }))] {
            state.root = .split(axis: .horizontal, children: [.leaf(Text("left")), .leaf(Text("right"))],
                                ratios: [0.5, 0.5])
            let graph = AttributeGraph()
            graph.update(from: view)
            #expect(drawn(graph)[0].contains("right"))
            state.root = .leaf(Text("alone"))
            #expect(graph.drain())
            #expect(drawn(graph)[0] == "alone")
            state.root = .split(axis: .vertical, children: [.leaf(Text("top")), .leaf(Text("bottom"))],
                                ratios: [0.5, 0.5])
            #expect(graph.drain())
            #expect(drawn(graph)[0] == "top")
        }
    }

    private func drawn(_ graph: AttributeGraph) -> [String] {
        var buffer = CellBuffer(width: 30, height: 6)
        let rect = Rect(x: 0, y: 0, width: 30, height: 6)
        Layout.measureAndPlace(graph: graph.root!, in: rect)
        GraphRenderer.render(graph.root!, into: &buffer, context: RenderContext(rect: rect))
        return buffer.rowTexts
    }
}
