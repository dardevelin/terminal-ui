import Observation
import Testing
@testable import TerminalUI

private enum Fixture {
    static let width = 30
    static let lines = 4
    static let rowCount = 10
    static let rows = (0..<rowCount).map(Row.init)
}

private struct Row: Identifiable { let id: Int }

@Observable
private final class Selection {
    var value: Int?
    var binding: Binding<Int?> { Binding(get: { self.value }, set: { self.value = $0 }) }
}

@MainActor
private final class Screen<Content: TerminalView> {
    let engine = FocusEngine()
    let graph = AttributeGraph()
    let width: Int
    let height: Int
    let view: Content

    init(width: Int = Fixture.width, height: Int = Fixture.lines, _ view: Content) {
        self.width = width
        self.height = height
        self.view = view
    }

    var root: AttributeNode { graph.root! }

    @discardableResult
    func frame() -> [String] {
        var environment = EnvironmentValues()
        environment.terminalSize = TerminalSize(cols: width, rows: height)
        var buffer = CellBuffer(width: width, height: height)
        let rect = Rect(x: 0, y: 0, width: width, height: height)
        GraphContext.$currentFocusEngine.withValue(engine) {
            GraphContext.$currentEnvironment.withValue(environment) {
                GraphContext.$currentProposedSize.withValue(Size(width: width, height: height)) {
                    graph.update(from: view)
                    Layout.measureAndPlace(graph: root, in: rect)
                    GraphRenderer.render(root, into: &buffer, context: RenderContext(rect: rect))
                }
            }
        }
        engine.rebuildIndex(root: root)
        if engine.keyboardFocusID == nil { engine.focusNext() }
        return buffer.rowTexts
    }

    var tabStops: Int { engine.collectFocusables(root).count }

    func press(_ key: Key) {
        _ = engine.routeKeyEvent(KeyEvent(key: key), root: root)
    }
}

@Suite("List keyboard navigation")
@MainActor
struct ListKeyboardNavigationTests {
    @Test(arguments: [Key.down, .up])
    func anUnselectedListStartsAtTheDirectionalEdge(key: Key) {
        let selection = Selection()
        let screen = Screen(List(Fixture.rows, selection: selection.binding, visibleCount: Fixture.lines) {
            Text("row \($0.id)")
        })
        screen.frame()
        screen.press(key)
        #expect(selection.value == (key == .down ? Fixture.rows.first?.id : Fixture.rows.last?.id))
        let drawn = screen.frame()
        #expect(drawn.contains { $0.hasPrefix("▸ row ") })
        screen.press(key == .down ? .up : .down)
        #expect(selection.value == (key == .down ? Fixture.rows.first?.id : Fixture.rows.last?.id))
        selection.value = nil
        screen.frame()
        screen.press(key)
        #expect(selection.value == (key == .down ? Fixture.rows.first?.id : Fixture.rows.last?.id))
    }

    @Test(arguments: [Key.down, .up])
    func anUnselectedTableUsesTheSameDirectionalEdge(key: Key) {
        let selection = Selection()
        let screen = Screen(Table(Fixture.rows, selection: selection.binding, visibleCount: Fixture.lines,
                                  columns: [TableColumn("Row") { "row \($0.id)" }], showHeader: false))
        screen.frame()
        screen.press(key)
        #expect(selection.value == (key == .down ? Fixture.rows.first?.id : Fixture.rows.last?.id))
    }

    // As SwiftUI's is: a list whose rows arrive later is focused when its
    // screen opens. One that fits has nothing to scroll, so its arrows go on
    // to whatever encloses it.
    @Test(arguments: [0, Fixture.lines], [nil, Fixture.lines] as [Int?])
    func aSelectionlessListThatFitsIsOneTabStopThatPassesItsArrowsOn(count: Int, visibleCount: Int?) {
        let screen = Screen(List(Array(Fixture.rows.prefix(count)), visibleCount: visibleCount) {
            Text("row \($0.id)")
        })
        let initial = screen.frame()
        #expect(screen.tabStops == 1)
        for key in [Key.down, .up, .pageDown, .end] {
            #expect(screen.engine.routeKeyEvent(KeyEvent(key: key), root: screen.root) == false, "\(key)")
        }
        #expect(screen.frame() == initial)
    }

    @Test(arguments: [Key.up, .down, .pageUp, .pageDown, .home, .end])
    func modifiedNavigationDoesNotScroll(key: Key) {
        let screen = Screen(List(Fixture.rows, visibleCount: Fixture.lines) { Text("row \($0.id)") })
        let initial = screen.frame()
        let result = screen.engine.routeKeyEvent(KeyEvent(key: key, modifiers: .shift), root: screen.root)
        #expect(result == false, "a modified key is left to enclosing handlers")
        #expect(screen.frame() == initial)
    }

    @Test(arguments: [nil, Fixture.lines] as [Int?])
    func aSelectionlessListScrollsWithEveryNavigationKey(visibleCount: Int?) {
        let screen = Screen(List(Fixture.rows, visibleCount: visibleCount) { Text("row \($0.id)") })
        let initial = screen.frame()
        #expect(screen.tabStops == 1)
        screen.press(.down)
        let down = screen.frame()
        #expect(down.contains("  ▲ 1 more"))
        screen.press(.up)
        #expect(screen.frame() == initial)
        screen.press(.pageDown)
        let page = screen.frame()
        let firstPageRows = Fixture.lines - 1
        #expect(page.contains("  ▲ \(firstPageRows) more"))
        screen.press(.pageUp)
        let middlePageRows = Fixture.lines - 2
        #expect(screen.frame().contains("  ▲ \(firstPageRows - middlePageRows) more"))
        screen.press(.end)
        let end = screen.frame()
        #expect(end.last == "  row \(Fixture.rows.last!.id)")
        screen.press(.down)
        #expect(screen.frame() == end)
        screen.press(.home)
        #expect(screen.frame() == initial)
        screen.press(.up)
        #expect(screen.frame() == initial)
    }
}
