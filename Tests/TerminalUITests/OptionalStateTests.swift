import Testing
@testable import TerminalUI

// SwiftUI's `@State var selection: Int?` needs no `= nil`: `State` has an
// `init()` where its value is `ExpressibleByNilLiteral`. A view with an
// initializer of its own then compiles without assigning the property, and
// the state starts at nil. The wrapper must be keyed and bound to its node
// as one written `= nil` is: by its declaration, and by the graph before the
// body, so a closure that runs later reaches the slot.

/// Values a handler saw, kept outside the view so the test can read them.
private final class Log {
    var values: [Int?] = []
}

/// Two optional states with no initial value, in a view whose initializer
/// assigns neither: each is made by the wrapper's `init()`.
private struct Chooser: TerminalView {
    let log: Log
    @TerminalState var selection: Int?
    @TerminalState var name: String?

    init(log: Log) {
        self.log = log
    }

    var body: some TerminalView {
        Text("\(selection.map(String.init) ?? "none") \(name ?? "anon")")
            .focusable()
            .onKeyPress { event in
                switch event.key {
                case .enter:
                    log.values.append(selection)
                    selection = (selection ?? 0) + 1
                case .character("n"):
                    name = "ada"
                default:
                    return .ignored
                }
                return .handled
            }
    }
}

/// The same view written with `= nil`, the form that always compiled.
private struct ExplicitChooser: TerminalView {
    let log: Log
    @TerminalState var selection: Int? = nil
    @TerminalState var name: String? = nil

    init(log: Log) {
        self.log = log
    }

    var body: some TerminalView {
        Text("\(selection.map(String.init) ?? "none") \(name ?? "anon")")
    }
}

/// A body that never reads its state: only the key handler does, so only a
/// wrapper the graph bound before the body reaches the slot.
private struct SilentChooser: TerminalView {
    let log: Log
    @TerminalState var selection: Int?

    init(log: Log) {
        self.log = log
    }

    var body: some TerminalView {
        Text("press").focusable().onKeyPress { event in
            guard event.key == .enter else { return .ignored }
            selection = (selection ?? 0) + 1
            log.values.append(selection)
            return .handled
        }
    }
}

/// No initializer of its own: the memberwise one still needs no argument
/// for the state.
private struct MemberwiseChooser: TerminalView {
    @TerminalState var selection: Int?

    var body: some TerminalView {
        Text(selection.map(String.init) ?? "none")
    }
}

/// The wrapper made by hand in an initializer, as SwiftUI's
/// `_selection = State()` is.
private struct AssignedChooser: TerminalView {
    let log: Log
    @TerminalState var selection: Int?

    init(log: Log) {
        self.log = log
        _selection = TerminalState()
    }

    var body: some TerminalView {
        Text("press").focusable().onKeyPress { event in
            guard event.key == .enter else { return .ignored }
            log.values.append(selection)
            selection = (selection ?? 0) + 1
            return .handled
        }
    }
}

@MainActor
private final class Harness<Root: TerminalView> {
    let graph = AttributeGraph()
    let engine = FocusEngine()
    private(set) var buffer = CellBuffer(width: 20, height: 2)
    private let root: () -> Root

    init(_ root: @escaping () -> Root) {
        self.root = root
        frame()
        engine.focusNext()
    }

    /// Rebuilds from a fresh view value, as a parent's body running again
    /// does, then drains and draws.
    func frame() {
        let rect = Rect(x: 0, y: 0, width: 20, height: 2)
        GraphContext.$currentFocusEngine.withValue(engine) {
            graph.update(from: root())
            var frames = 0
            while graph.hasDirtyNodes && frames < 10 {
                graph.drain()
                frames += 1
            }
            Layout.measureAndPlace(graph: graph.root!, in: rect)
            buffer = CellBuffer(width: 20, height: 2)
            GraphRenderer.render(graph.root!, into: &buffer, context: RenderContext(rect: rect))
            engine.rebuildIndex(root: graph.root!)
        }
    }

    func press(_ key: Key = .enter) {
        _ = engine.routeKeyEvent(KeyEvent(key: key), root: graph.root!)
        frame()
    }

    var firstRow: String { buffer.rowTexts.first ?? "" }

    /// The state slots' keys on the node that holds them.
    var slotKeys: Set<String> {
        var node = graph.root
        while let current = node, current.stateSlots.isEmpty { node = current.children.first }
        return Set(node?.stateSlots.keys ?? [:].keys)
    }
}

@Suite("@TerminalState of an optional needs no initial value")
@MainActor
struct OptionalStateTests {

    @Test("with no initial value an optional state starts at nil")
    func startsAtNil() {
        let harness = Harness { Chooser(log: Log()) }
        #expect(harness.firstRow == "none anon")
    }

    @Test("a value written by a handler lasts across rebuilds of the view")
    func writesLast() {
        let log = Log()
        let harness = Harness { Chooser(log: log) }
        harness.press()
        harness.press()
        #expect(log.values == [nil, 1])
        #expect(harness.firstRow == "2 anon")
        harness.frame()
        #expect(harness.firstRow == "2 anon")
    }

    @Test("two optional states in one view keep separate slots")
    func separateSlots() {
        let harness = Harness { Chooser(log: Log()) }
        harness.press(.character("n"))
        #expect(harness.firstRow == "none ada")
        harness.press()
        #expect(harness.firstRow == "1 ada")
        #expect(harness.slotKeys.count == 2, "\(harness.slotKeys)")
    }

    @Test("its slot is keyed by its declaration, as a state written = nil is")
    func keyedByDeclaration() {
        let bare = Harness { Chooser(log: Log()) }.slotKeys
        let explicit = Harness { ExplicitChooser(log: Log()) }.slotKeys
        #expect(bare.count == 2 && explicit.count == 2)
        // Both pairs are keys of this file, a line and column each: the
        // declarations', not a line inside the wrapper or an initializer.
        for key in bare.union(explicit) {
            #expect(key.contains("OptionalStateTests.swift:"), "\(key)")
        }
        #expect(bare.isDisjoint(with: explicit))
    }

    @Test("the graph binds it before the body, for a handler the body never reads")
    func boundBeforeTheBody() {
        let log = Log()
        let harness = Harness { SilentChooser(log: log) }
        harness.press()
        harness.press()
        #expect(log.values == [1, 2])
    }

    @Test("TerminalState() makes an optional state that starts at nil")
    func madeByHand() {
        let log = Log()
        let harness = Harness { AssignedChooser(log: log) }
        harness.press()
        harness.press()
        #expect(log.values == [nil, 1])
        #expect(TerminalState<String?>().wrappedValue == nil)
    }

    @Test("a view with no initializer of its own is made without the state")
    func memberwise() {
        let harness = Harness { MemberwiseChooser() }
        #expect(harness.firstRow == "none")
        // The memberwise initializer still takes the state's first value.
        #expect(Harness { MemberwiseChooser(selection: 3) }.firstRow == "3")
    }
}
