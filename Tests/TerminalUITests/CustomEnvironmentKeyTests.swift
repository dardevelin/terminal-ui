import Testing
@testable import TerminalUI

// SwiftUI lets an app add its own environment values: a type conforming to
// `EnvironmentKey` names the value and its default, and a property in an
// extension of `EnvironmentValues` reads and writes it through
// `self[Key.self]`. From there it is an environment value like any other —
// `.environment(\.key, value)` sets it for a subtree, the innermost setting
// wins, and a body that read it runs again when it changes, and only then.

private struct GreetingKey: EnvironmentKey {
    static let defaultValue = "hello"
}

/// A second key of the same value type: keys are told apart by their type,
/// not by what they hold.
private struct FarewellKey: EnvironmentKey {
    static let defaultValue = "bye"
}

extension EnvironmentValues {
    fileprivate var greeting: String {
        get { self[GreetingKey.self] }
        set { self[GreetingKey.self] = newValue }
    }

    fileprivate var farewell: String {
        get { self[FarewellKey.self] }
        set { self[FarewellKey.self] = newValue }
    }
}

private struct Greeting: TerminalView {
    @TerminalEnvironment(\.greeting) var greeting
    var body: some TerminalView { Text(greeting) }
}

private struct Both: TerminalView {
    @TerminalEnvironment(\.greeting) var greeting
    @TerminalEnvironment(\.farewell) var farewell
    var body: some TerminalView { Text("\(greeting) \(farewell)") }
}

/// Holds a reader without reading anything itself, so its inputs never
/// change and the update walk skips it.
private struct Panel: TerminalView {
    var body: some TerminalView {
        VStack(spacing: 0) {
            Greeting()
            Text("plain")
        }
    }
}

private struct Root: TerminalView {
    let greeting: String
    var body: some TerminalView {
        Panel().environment(\.greeting, greeting)
    }
}

/// Values a handler saw, kept outside the view so the test can read them.
private final class Log {
    var values: [String] = []
}

private struct GreetsOnEnter: TerminalView {
    let log: Log
    @TerminalEnvironment(\.greeting) private var greeting

    var body: some TerminalView {
        Text("greeter").focusable().onKeyPress { event in
            guard event.key == .enter else { return .ignored }
            log.values.append(greeting)
            return .handled
        }
    }
}

@MainActor
private func rows(_ graph: AttributeGraph, width: Int = 12, height: Int = 2) -> [String] {
    var buffer = CellBuffer(width: width, height: height)
    let rect = Rect(x: 0, y: 0, width: width, height: height)
    GraphContext.$currentEnvironment.withValue(EnvironmentValues()) {
        Layout.measureAndPlace(graph: graph.root!, in: rect)
        GraphRenderer.render(graph.root!, into: &buffer, context: RenderContext(rect: rect))
    }
    return buffer.rowTexts
}

@MainActor
private func update(_ graph: AttributeGraph, _ view: some TerminalView) {
    GraphContext.$currentEnvironment.withValue(EnvironmentValues()) { _ = graph.update(from: view) }
}

@Suite("An app's own environment keys")
@MainActor
struct CustomEnvironmentKeyTests {

    @Test func aKeyNoAncestorSetReadsItsDefault() {
        #expect(EnvironmentValues().greeting == "hello")

        let graph = AttributeGraph()
        update(graph, Greeting())
        #expect(rows(graph).first == "hello")
    }

    @Test func aValueSetAboveIsRead() {
        let graph = AttributeGraph()
        update(graph, Greeting().environment(\.greeting, "hi"))
        #expect(rows(graph).first == "hi")
    }

    @Test func theInnermostSettingWinsAndStaysInItsSubtree() {
        let graph = AttributeGraph()
        update(graph, VStack(spacing: 0) {
            Greeting().environment(\.greeting, "inner")
            Greeting()
        }.environment(\.greeting, "outer"))
        #expect(rows(graph) == ["inner", "outer"])
    }

    @Test func keysOfOneValueTypeAreSeparate() {
        var environment = EnvironmentValues()
        environment.greeting = "hey"
        #expect(environment.greeting == "hey")
        #expect(environment.farewell == "bye")

        let graph = AttributeGraph()
        update(graph, Both().environment(\.farewell, "ciao"))
        #expect(rows(graph).first == "hello ciao")
    }

    @Test func aTransformEditsTheInheritedValue() {
        let graph = AttributeGraph()
        update(graph, Greeting()
            .transformEnvironment(\.greeting) { $0 += "!" }
            .environment(\.greeting, "hi"))
        #expect(rows(graph).first == "hi!")
    }

    @Test func aChangedValueRunsOnlyTheBodyThatReadIt() {
        let graph = AttributeGraph()
        update(graph, Root(greeting: "hi"))
        #expect(rows(graph) == ["hi", "plain"])
        graph.resetFrameStats()

        // Root's own input changed, so it runs; of everything under it, only
        // the body that read the key does.
        update(graph, Root(greeting: "yo"))
        #expect(graph.bodyEvaluationCount == 2)
        #expect(rows(graph) == ["yo", "plain"])
    }

    @Test func anUnchangedValueRunsNothing() {
        let graph = AttributeGraph()
        update(graph, Panel().environment(\.greeting, "hi"))
        graph.resetFrameStats()

        update(graph, Panel().environment(\.greeting, "hi"))
        #expect(graph.bodyEvaluationCount == 0)
    }

    @Test func aHandlerReadsTheValueWhereItsViewIs() {
        let log = Log()
        let graph = AttributeGraph()
        let engine = FocusEngine()
        let view = GreetsOnEnter(log: log).environment(\.greeting, "from the handler")
        GraphContext.$currentFocusEngine.withValue(engine) {
            update(graph, view)
            _ = rows(graph)
            engine.rebuildIndex(root: graph.root!)
        }
        engine.focusNext()

        _ = engine.routeKeyEvent(KeyEvent(key: .enter), root: graph.root!)

        #expect(log.values == ["from the handler"])
    }
}
