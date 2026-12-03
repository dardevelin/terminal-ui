import Observation
import Testing
@testable import TerminalUI

// An app could not write a modifier of its own: `ViewModifier` was a marker
// the graph interpreted type by type, with no `body(content:)`, so a reusable
// look was an `extension TerminalView` function — one that could hold no
// state. A modifier now has SwiftUI's shape: `body(content:)` places the view
// it is applied to, `.modifier(_:)` applies it, and it may hold
// `@TerminalState` and read `@TerminalEnvironment` as a view does.

private struct ToneKey: EnvironmentKey {
    static let defaultValue = "plain"
}

extension EnvironmentValues {
    fileprivate var tone: String {
        get { self[ToneKey.self] }
        set { self[ToneKey.self] = newValue }
    }
}

/// Lays out and draws a frame as the runtime does, one string per line with
/// its trailing blanks dropped.
@MainActor
private func render(_ graph: AttributeGraph, width: Int = 20, height: Int) -> [String] {
    var buffer = CellBuffer(width: width, height: height)
    if let root = graph.root {
        let rect = Rect(x: 0, y: 0, width: width, height: height)
        GraphContext.$currentEnvironment.withValue(EnvironmentValues()) {
            Layout.measureAndPlace(graph: root, in: rect)
            GraphRenderer.render(root, into: &buffer, context: RenderContext(rect: rect))
        }
    }
    return buffer.rowTexts
}

@MainActor
private func update(_ graph: AttributeGraph, _ view: some TerminalView) {
    GraphContext.$currentEnvironment.withValue(EnvironmentValues()) { _ = graph.update(from: view) }
}

@MainActor
private func drain(_ graph: AttributeGraph) {
    GraphContext.$currentEnvironment.withValue(EnvironmentValues()) { _ = graph.drain() }
}

@MainActor
private func drawn(_ view: some TerminalView, width: Int = 20, height: Int) -> [String] {
    let graph = AttributeGraph()
    update(graph, view)
    return render(graph, width: width, height: height)
}

// MARK: - Modifiers

private struct Card: ViewModifier {
    func body(content: Content) -> some TerminalView {
        content
            .padding(.horizontal, 1)
            .border(.rounded)
    }
}

private struct Brackets: ViewModifier {
    let open: String
    let close: String
    func body(content: Content) -> some TerminalView {
        HStack(spacing: 0) {
            Text(open)
            content
            Text(close)
        }
    }
}

/// What a modifier's state held when its body last ran, and a way to change it.
private final class Seen {
    var values: [String: Int] = [:]
    var bindings: [String: Binding<Int>] = [:]
}

private struct Tally: ViewModifier {
    let key: String
    let seen: Seen
    @TerminalState var taps = 0
    func body(content: Content) -> some TerminalView {
        seen.values[key] = taps
        seen.bindings[key] = $taps
        return HStack(spacing: 1) {
            content
            Text("\(taps)")
        }
    }
}

private struct ToneTag: ViewModifier {
    @TerminalEnvironment(\.tone) var tone
    func body(content: Content) -> some TerminalView {
        HStack(spacing: 1) {
            content
            Text(tone)
        }
    }
}

private struct ToneLabel: TerminalView {
    @TerminalEnvironment(\.tone) var tone
    var body: some TerminalView { Text(tone) }
}

/// Counts body runs; equal by identity, so a view or modifier holding it
/// compares equal to the next value holding the same one.
private final class Runs: Equatable {
    var count = 0
    static func == (lhs: Runs, rhs: Runs) -> Bool { lhs === rhs }
}

private struct Counted: ViewModifier {
    let title: String
    let runs: Runs
    func body(content: Content) -> some TerminalView {
        runs.count += 1
        return VStack(spacing: 0) {
            Text(title)
            content
        }
    }
}

/// `Counted` written as a view, the yardstick for how often a body runs.
private struct CountedView: TerminalView {
    let title: String
    let runs: Runs
    var body: some TerminalView {
        runs.count += 1
        return VStack(spacing: 0) {
            Text(title)
            Text("fixed")
        }
    }
}

/// Writes its state only from a closure its body makes, never reading it
/// there until `reveal` is set — so only the graph's binding of the wrapper,
/// not a read in the body, can have pointed it at the node.
private struct Arrivals: ViewModifier {
    let reveal: Bool
    @TerminalState var arrivals = 0
    func body(content: Content) -> some TerminalView {
        VStack(spacing: 0) {
            content.onAppear { arrivals += 1 }
            if reveal {
                Text("arrived \(arrivals)")
            }
        }
    }
}

/// A conformance as `ViewModifier` was written before it had a body: a
/// marker naming its payload. It still compiles, and has no body.
private struct Marker: ViewModifier {
    typealias ModifierType = Int
}

// MARK: - Views

private struct Counter: TerminalView {
    let seen: Seen
    @TerminalState var count = 0
    var body: some TerminalView {
        seen.values["content"] = count
        seen.bindings["content"] = $count
        return Text("count \(count)")
    }
}

private struct TallyPage: TerminalView {
    let heading: String
    let seen: Seen
    var body: some TerminalView {
        VStack(spacing: 0) {
            Text(heading)
            Text("a").modifier(Tally(key: "a", seen: seen))
            Text("b").modifier(Tally(key: "b", seen: seen))
        }
    }
}

private struct ContentStatePage: TerminalView {
    let seen: Seen
    var body: some TerminalView {
        Counter(seen: seen).modifier(Tally(key: "outer", seen: seen))
    }
}

private struct CountedPage: TerminalView {
    let heading: String
    let title: String
    let runs: Runs
    var body: some TerminalView {
        VStack(spacing: 0) {
            Text(heading)
            Text("fixed").modifier(Counted(title: title, runs: runs))
        }
    }
}

private struct CountedViewPage: TerminalView {
    let heading: String
    let title: String
    let runs: Runs
    var body: some TerminalView {
        VStack(spacing: 0) {
            Text(heading)
            CountedView(title: title, runs: runs)
        }
    }
}

@Suite("An app writes its own modifiers, with SwiftUI's ViewModifier")
@MainActor
struct CustomViewModifierTests {

    // MARK: Drawing

    @Test func aModifierWrappingContentInABorderAndPaddingDrawsIt() {
        let applied = HStack(spacing: 0) {
            Text("hi").modifier(Card())
            Spacer()
        }
        let inline = HStack(spacing: 0) {
            Text("hi").padding(.horizontal, 1).border(.rounded)
            Spacer()
        }
        #expect(drawn(applied, height: 3) == ["╭────╮", "│ hi │", "╰────╯"])
        #expect(drawn(Text("hi").modifier(Card()), height: 3)
                == drawn(Text("hi").padding(.horizontal, 1).border(.rounded), height: 3))
        #expect(drawn(applied, height: 3) == drawn(inline, height: 3))
    }

    @Test func aModifierDrawsWhatItsBodyWrittenInPlaceDraws() {
        let applied = HStack(spacing: 0) {
            Text("x").frame(maxWidth: .infinity).modifier(Brackets(open: "[", close: "]"))
            Text("|")
        }
        let inline = HStack(spacing: 0) {
            HStack(spacing: 0) {
                Text("[")
                Text("x").frame(maxWidth: .infinity)
                Text("]")
            }
            Text("|")
        }
        #expect(drawn(applied, width: 12, height: 1) == drawn(inline, width: 12, height: 1))
    }

    @Test func aBuiltInModifierAppliedWithModifierDrawsAsItsOwnMethodDoes() {
        #expect(drawn(Text("hi").modifier(BorderModifier(style: .rounded)), height: 3)
                == drawn(Text("hi").border(.rounded), height: 3))
    }

    @Test func aMarkerConformanceWrittenBeforeBodiesStillHasNone() {
        #expect(Marker.Body.self == Never.self)
        #expect(ModifiedView<Text, Marker>.Body.self == Never.self)
        #expect(ModifiedView<Text, PaddingModifier>.Body.self == Never.self)
    }

    @Test func modifiersCompose() {
        let view = Text("x")
            .modifier(Brackets(open: "[", close: "]"))
            .modifier(Brackets(open: "<", close: ">"))
        #expect(drawn(view, height: 1) == ["<[x]>"])
    }

    // MARK: State

    @Test func aModifiersStateSurvivesFramesAndIsItsSitesOwn() {
        let seen = Seen()
        let graph = AttributeGraph()
        update(graph, TallyPage(heading: "one", seen: seen))
        #expect(render(graph, height: 3) == ["one", "a 0", "b 0"])

        seen.bindings["a"]?.wrappedValue = 2
        drain(graph)
        #expect(render(graph, height: 3) == ["one", "a 2", "b 0"])

        update(graph, TallyPage(heading: "two", seen: seen))
        #expect(seen.values == ["a": 2, "b": 0])
        #expect(render(graph, height: 3) == ["two", "a 2", "b 0"])
    }

    @Test func theContentKeepsItsOwnStateWhenTheModifierRunsAgain() {
        let seen = Seen()
        let graph = AttributeGraph()
        update(graph, ContentStatePage(seen: seen))
        seen.bindings["content"]?.wrappedValue = 4
        drain(graph)
        #expect(render(graph, height: 1) == ["count 4 0"])

        seen.bindings["outer"]?.wrappedValue = 1
        drain(graph)
        #expect(seen.values == ["content": 4, "outer": 1])
        #expect(render(graph, height: 1) == ["count 4 1"])
    }

    @Test func aClosureTheBodyMadeWritesTheModifiersState() {
        let graph = AttributeGraph()
        update(graph, Text("x").modifier(Arrivals(reveal: false)))
        update(graph, Text("x").modifier(Arrivals(reveal: true)))
        #expect(render(graph, height: 2) == ["x", "arrived 1"])
    }

    // MARK: Environment

    @Test func aModifierReadsTheEnvironmentWhereItIsApplied() {
        let above = Text("x").modifier(ToneTag()).environment(\.tone, "loud")
        #expect(drawn(above, height: 1) == ["x loud"])

        // Set below the modifier, the value reaches the content and not the
        // modifier, as in SwiftUI.
        let below = ToneLabel().environment(\.tone, "loud").modifier(ToneTag())
        #expect(drawn(below, height: 1) == ["loud plain"])
    }

    @Test func aModifierSeesAChangedEnvironment() {
        let graph = AttributeGraph()
        update(graph, Text("x").modifier(ToneTag()).environment(\.tone, "soft"))
        update(graph, Text("x").modifier(ToneTag()).environment(\.tone, "loud"))
        #expect(render(graph, height: 1) == ["x loud"])
    }

    // MARK: Identity

    @Test func anUnchangedModifierRunsNoMoreThanTheSameViewWould() {
        let modifierRuns = Runs()
        let modifierGraph = AttributeGraph()
        update(modifierGraph, CountedPage(heading: "one", title: "t", runs: modifierRuns))
        update(modifierGraph, CountedPage(heading: "two", title: "t", runs: modifierRuns))

        let viewRuns = Runs()
        let viewGraph = AttributeGraph()
        update(viewGraph, CountedViewPage(heading: "one", title: "t", runs: viewRuns))
        update(viewGraph, CountedViewPage(heading: "two", title: "t", runs: viewRuns))

        #expect(modifierRuns.count == 1)
        #expect(modifierRuns.count == viewRuns.count)
        #expect(render(modifierGraph, height: 3) == ["two", "t", "fixed"])
    }

    @Test func aChangedModifierPropertyRunsItsBodyAgain() {
        let runs = Runs()
        let graph = AttributeGraph()
        update(graph, CountedPage(heading: "one", title: "t", runs: runs))
        update(graph, CountedPage(heading: "one", title: "u", runs: runs))
        #expect(runs.count == 2)
        #expect(render(graph, height: 3) == ["one", "u", "fixed"])
    }
}
