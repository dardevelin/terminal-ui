import Observation
import Synchronization
import Testing
@testable import TerminalUI

// In SwiftUI, `@State` works in every closure a view's body makes: an
// `onAppear`, an `onChange`, a button's action, a `.task`. They all run after
// the body has returned, and `@TerminalState` found its slot only while a
// body ran, so in them a read gave the initial value and a write went
// nowhere. These hold the wrapper to SwiftUI's behaviour, and its slot to the
// view's identity.

/// Values a handler saw, kept outside the view so the test can read them.
private final class Log {
    var values: [Int] = []
}

@Observable
private final class Source {
    var value = 0
}

private struct AppearCounter: TerminalView {
    var start = 5
    @TerminalState var count = 0

    var body: some TerminalView {
        Text("count \(count)").onAppear { count = start }
    }
}

private struct Echo: TerminalView {
    let source: Source
    @TerminalState var seen = -1

    var body: some TerminalView {
        Text("seen \(seen)").onChange(of: source.value) { _, new in seen = new }
    }
}

private struct Presses: TerminalView {
    let log: Log
    @TerminalState var count = 0

    var body: some TerminalView {
        Text("presses \(count)").focusable().onKeyPress { event in
            guard event.key == .enter else { return .ignored }
            log.values.append(count)
            count += 1
            return .handled
        }
    }
}

/// A body that never reads its state: only the button's action does.
private struct SilentCounter: TerminalView {
    let log: Log
    @TerminalState var hits = 0

    var body: some TerminalView {
        Button("hit") {
            hits += 1
            log.values.append(hits)
        }
    }
}

private struct Loader: TerminalView {
    @TerminalState var status = "loading"

    var body: some TerminalView {
        Text(status).task { status = "loaded" }
    }
}

/// A projection made where the graph lays the view out, not in `body`.
private struct ProjectedInReader: TerminalView {
    @TerminalState var count = 0

    var body: some TerminalView {
        VStack {
            Text("count \(count)")
            GeometryReader { _ in
                Text("reader").focusable().onKeyPress { event in
                    guard event.key == .enter else { return .ignored }
                    $count.wrappedValue += 1
                    return .handled
                }
            }
        }
    }
}

/// State held a level down, in a value the view keeps: the graph binds a
/// view's own wrappers, and this one is bound by the body that reads it.
private struct Tally {
    @TerminalState var count = 0
}

private struct NestedState: TerminalView {
    let tally = Tally()

    var body: some TerminalView {
        Text("tally \(tally.count)").focusable().onKeyPress { event in
            guard event.key == .enter else { return .ignored }
            tally.count += 1
            return .handled
        }
    }
}

/// One generic view type serves both rows, with its wrapper at the same
/// place in each.
private struct Labelled<Label: CustomStringConvertible>: TerminalView {
    let label: Label
    @TerminalState var count = 0

    var body: some TerminalView {
        Text("\(label) \(count)").onAppear { count = label.description.count }
    }
}

private struct RingsBell: TerminalView {
    @TerminalEnvironment(\.bell) private var bell

    var body: some TerminalView {
        Text("ring").focusable().onKeyPress { event in
            guard event.key == .enter else { return .ignored }
            bell()
            return .handled
        }
    }
}

/// A graph driven as the runtime drives it: each frame updates or drains,
/// lays out, draws and indexes the handlers.
@MainActor
private final class Harness<Root: TerminalView> {
    let graph = AttributeGraph()
    let engine = FocusEngine()
    private let width = 30
    private let height = 6
    private(set) var buffer: CellBuffer

    init(_ root: Root) {
        buffer = CellBuffer(width: width, height: height)
        update(root)
    }

    private func frame(_ work: () -> Void) {
        var environment = EnvironmentValues()
        environment.terminalSize = TerminalSize(cols: width, rows: height)
        let rect = Rect(x: 0, y: 0, width: width, height: height)
        GraphContext.$currentFocusEngine.withValue(engine) {
            GraphContext.$currentEnvironment.withValue(environment) {
                GraphContext.$currentProposedSize.withValue(Size(width: width, height: height)) {
                    work()
                    Layout.measureAndPlace(graph: graph.root!, in: rect)
                    buffer = CellBuffer(width: width, height: height)
                    GraphRenderer.render(graph.root!, into: &buffer, context: RenderContext(rect: rect))
                }
            }
            engine.rebuildIndex(root: graph.root!)
        }
    }

    func update(_ root: Root) {
        frame { graph.update(from: root) }
        settle()
    }

    /// Drains until nothing is due, as the frame loop would over the frames
    /// that follow a change.
    func settle() {
        var frames = 0
        while graph.hasDirtyNodes && frames < 10 {
            frame { graph.drain() }
            frames += 1
        }
    }

    func press(_ key: Key = .enter) {
        _ = engine.routeKeyEvent(KeyEvent(key: key), root: graph.root!)
        settle()
    }

    var rows: [String] { buffer.rowTexts }
}

@MainActor
private func taskNode(in node: AttributeNode) -> AttributeNode? {
    if case .modifier(.task) = node.kind { return node }
    for child in node.children {
        if let found = taskNode(in: child) { return found }
    }
    return nil
}

@Suite("@TerminalState in the closures a body makes")
@MainActor
struct StateInClosuresTests {

    @Test("a write in onAppear lands and is drawn")
    func onAppearWriteLands() {
        let harness = Harness(AppearCounter())
        #expect(harness.rows.first == "count 5")
    }

    @Test("a write in onChange lands")
    func onChangeWriteLands() {
        let source = Source()
        let harness = Harness(Echo(source: source))
        #expect(harness.rows.first == "seen -1")

        source.value = 3
        harness.settle()
        #expect(harness.rows.first == "seen 3")
    }

    @Test("a handler reads the current value, not the initial one")
    func handlerReadsCurrentValue() {
        let log = Log()
        let harness = Harness(Presses(log: log))
        harness.engine.focusNext()

        harness.press()
        harness.press()
        harness.press()

        #expect(log.values == [0, 1, 2])
        #expect(harness.rows.first == "presses 3")
    }

    @Test("handlers that run before the next frame see each other's writes")
    func handlersBetweenFramesShareTheSlot() {
        let log = Log()
        let harness = Harness(Presses(log: log))
        harness.engine.focusNext()

        for _ in 0..<3 {
            _ = harness.engine.routeKeyEvent(KeyEvent(key: .enter), root: harness.graph.root!)
        }
        harness.settle()

        #expect(log.values == [0, 1, 2])
        #expect(harness.rows.first == "presses 3")
    }

    @Test("an action reaches state its body never reads")
    func stateOnlyAHandlerReads() {
        let log = Log()
        let harness = Harness(SilentCounter(log: log))
        harness.engine.focusNext()

        harness.press()
        harness.press()

        #expect(log.values == [1, 2])
    }

    @Test("a write in a task lands")
    func taskWriteLands() async {
        let harness = Harness(Loader())
        guard let work = taskNode(in: harness.graph.root!)?.lifecycleTask else {
            Issue.record("no task started")
            return
        }
        #expect(await finishes(within: eventualLimit) { await work.value })

        harness.settle()
        #expect(harness.rows.first == "loaded")
    }

    @Test("two instances of one view keep separate values")
    func stateIsPerInstance() {
        let harness = Harness(VStack {
            AppearCounter(start: 1)
            AppearCounter(start: 2)
        })
        #expect(Array(harness.rows.prefix(2)) == ["count 1", "count 2"])
    }

    @Test("a new value from the parent keeps the slot")
    func parentUpdateKeepsTheSlot() {
        let log = Log()
        let harness = Harness(Presses(log: log))
        harness.engine.focusNext()
        harness.press()
        harness.press()

        harness.update(Presses(log: log))
        harness.press()

        #expect(log.values == [0, 1, 2])
        #expect(harness.rows.first == "presses 3")
    }

    @Test("a changed id starts the state again")
    func idChangeResetsTheSlot() {
        let log = Log()
        let harness = Harness(Presses(log: log).id(1))
        harness.engine.focusNext()
        harness.press()
        harness.press()
        #expect(harness.rows.first == "presses 2")

        harness.update(Presses(log: log).id(2))
        #expect(harness.rows.first == "presses 0")
        harness.engine.focusNext()
        harness.press()
        #expect(harness.rows.first == "presses 1")
        #expect(log.values == [0, 1, 0])
    }

    @Test("a binding projected outside body reaches the view's slot")
    func projectionOutsideBody() {
        let harness = Harness(ProjectedInReader())
        harness.engine.focusNext()

        harness.press()

        #expect(harness.rows.first == "count 1")
    }

    @Test("state nested in a value the view holds is reached from a handler")
    func nestedStateFromAHandler() {
        let harness = Harness(NestedState())
        harness.engine.focusNext()

        harness.press()
        harness.press()

        #expect(harness.rows.first == "tally 2")
    }

    @Test("each specialisation of a generic view keeps its own state")
    func genericViewState() {
        let harness = Harness(VStack {
            Labelled(label: "ab")
            Labelled(label: 12345)
        })
        #expect(Array(harness.rows.prefix(2)) == ["ab 2", "12345 5"])
    }

    @Test("@TerminalEnvironment in a handler reads the view's environment")
    func environmentInAHandler() {
        final class Rung: Sendable { let count = Atomic(0) }
        let rung = Rung()
        let harness = Harness(RingsBell().environment(\.bell, BellAction {
            rung.count.add(1, ordering: .relaxed)
        }))
        harness.engine.focusNext()

        harness.press()

        #expect(rung.count.load(ordering: .relaxed) == 1)
    }
}
