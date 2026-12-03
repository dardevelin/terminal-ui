import Observation
import Testing
@testable import TerminalUI

// `List` took only a collection, and a selection of one row. SwiftUI's
// forms are here too: rows written out in a view builder, static views and
// `ForEach`es mixed, each one row, selectable by its `.tag(_:)` or, in a
// `ForEach`, by its id; and a selection of several rows, a `Set`, whose
// cursor is apart from what is selected.

private struct Row: Identifiable { let id: Int }

private let fewRows = (0..<3).map(Row.init)
private let manyRows = (0..<10).map(Row.init)

@Observable
private final class One<Value: Hashable> {
    var value: Value?
    init(_ value: Value? = nil) { self.value = value }
    var binding: Binding<Value?> { Binding(get: { self.value }, set: { self.value = $0 }) }
}

@Observable
private final class Several<Value: Hashable> {
    var values: Set<Value>
    init(_ values: Set<Value> = []) { self.values = values }
    var binding: Binding<Set<Value>> { Binding(get: { self.values }, set: { self.values = $0 }) }
}

/// A view drawn frame by frame as the runtime draws it, its first control
/// focused at launch, with keys and clicks routed as the runtime routes them.
@MainActor
private final class Screen<Content: TerminalView> {
    let engine = FocusEngine()
    let graph = AttributeGraph()
    let width: Int
    let height: Int
    let view: () -> Content
    private(set) var buffer: CellBuffer

    init(width: Int = 24, height: Int = 6, _ view: @escaping () -> Content) {
        self.width = width
        self.height = height
        self.view = view
        self.buffer = CellBuffer(width: width, height: height)
    }

    var root: AttributeNode { graph.root! }

    @discardableResult
    func frame() -> [String] {
        var environment = EnvironmentValues()
        environment.terminalSize = TerminalSize(cols: width, rows: height)
        buffer = CellBuffer(width: width, height: height)
        let rect = Rect(x: 0, y: 0, width: width, height: height)
        GraphContext.$currentFocusEngine.withValue(engine) {
            GraphContext.$currentEnvironment.withValue(environment) {
                GraphContext.$currentProposedSize.withValue(Size(width: width, height: height)) {
                    graph.update(from: view())
                    Layout.measureAndPlace(graph: root, in: rect)
                    GraphRenderer.render(root, into: &buffer, context: RenderContext(rect: rect))
                }
            }
        }
        engine.rebuildIndex(root: root)
        if engine.keyboardFocusID == nil { engine.focusNext() }
        return buffer.rowTexts
    }

    @discardableResult
    func press(_ key: Key, _ modifiers: KeyModifiers = []) -> Bool {
        engine.routeKeyEvent(KeyEvent(key: key, modifiers: modifiers), root: root)
    }

    func click(line: Int, _ modifiers: KeyModifiers = []) {
        engine.handlePress(PointerPress(x: 3, y: line, modifiers: modifiers), root: root)
    }

    /// Whether the row drawn at `line` is filled as selected, read from the
    /// first cell after the cursor column: what marks a row selected among
    /// several.
    func isHighlighted(line: Int) -> Bool {
        buffer[ListRowMarker.width, line].style.background == DefaultTheme().backgroundSelected
    }

    var tabStops: Int { engine.collectFocusables(root).count }
}

/// Counts the rows a `ForEach` in a builder list is asked to build.
private final class Built {
    var count = 0
}

/// A row with state of its own, to see whether it is kept.
private struct Counter: TerminalView {
    let counts: Counts
    @TerminalState var count = 0
    var body: some TerminalView {
        counts.binding = $count
        return Text("count \(count)")
    }
}

private final class Counts {
    var binding: Binding<Int>?
}

@Suite("List takes SwiftUI's forms: rows in a builder, a set selection")
@MainActor
struct ListFormsTests {

    // MARK: Rows written in a builder

    @Test func eachViewInTheBuilderIsARow() {
        let screen = Screen { List { Text("alpha"); Text("beta") } }
        let drawn = screen.frame()
        #expect(drawn.prefix(2) == ["  alpha", "  beta"])
        #expect(screen.tabStops == 1)
    }

    @Test func staticRowsAndForEachRowsMixInOrder() {
        let screen = Screen {
            List {
                Text("head")
                ForEach(fewRows) { Text("row \($0.id)") }
                if true { Text("tail") }
            }
        }
        #expect(screen.frame().prefix(5) == ["  head", "  row 0", "  row 1", "  row 2", "  tail"])
    }

    @Test func aGroupsViewsAreRowsOfTheList() {
        let screen = Screen {
            List {
                Group { Text("one"); Text("two") }
                Text("three")
            }
        }
        #expect(screen.frame().prefix(3) == ["  one", "  two", "  three"])
    }

    @Test func builderRowsScrollWithoutASelection() {
        let screen = Screen(height: 4) {
            List {
                Text("first")
                ForEach(manyRows) { Text("row \($0.id)") }
            }
        }
        let initial = screen.frame()
        #expect(initial.first == "  first")
        #expect(screen.press(.down))
        let scrolled = screen.frame()
        #expect(scrolled.first == "  ▲ 1 more")
        #expect(screen.press(.up))
        #expect(screen.frame() == initial)
    }

    // Only the rows in and beside the window are built, as with a collection.
    @Test func aForEachInTheBuilderBuildsOnlyTheRowsAroundTheWindow() {
        let built = Built()
        let data = (0..<10_000).map(Row.init)
        let screen = Screen(height: 6) {
            List {
                Text("title")
                ForEach(data) { row in
                    built.count += 1
                    return Text("row \(row.id)")
                }
            }
        }
        screen.frame()
        #expect(built.count < 100, "built \(built.count) rows of 10,000")
    }

    // A row is known by where it is written, as SwiftUI's is: one that
    // appears above it does not take its place or its state.
    @Test func aRowKeepsItsStateWhenAConditionalRowAppearsAboveIt() {
        let counts = Counts()
        final class Flag { var shown = false }
        let flag = Flag()
        let screen = Screen {
            List {
                if flag.shown { Text("banner") }
                Counter(counts: counts)
            }
        }
        screen.frame()
        counts.binding?.wrappedValue = 5
        #expect(screen.frame().first == "  count 5")
        flag.shown = true
        let drawn = screen.frame()
        #expect(drawn.prefix(2) == ["  banner", "  count 5"])
    }

    // MARK: Choosing builder rows

    @Test func taggedRowsAreSelectableAndUntaggedOnesAreSkipped() {
        let selection = One<String>()
        let screen = Screen {
            List(selection: selection.binding) {
                Text("Fruit")
                Text("apple").tag("apple")
                Text("pear").tag("pear")
                Text("Vegetables")
                Text("leek").tag("leek")
            }
        }
        screen.frame()
        screen.press(.down)
        #expect(selection.value == "apple")
        screen.press(.down)
        screen.press(.down)
        #expect(selection.value == "leek", "the untagged heading is passed over")
        #expect(screen.frame()[4] == "▸ leek")
        screen.press(.down)
        #expect(selection.value == "leek")
        screen.press(.home)
        #expect(selection.value == "apple")
        screen.press(.end)
        #expect(selection.value == "leek")
        screen.press(.up)
        #expect(selection.value == "pear")
    }

    @Test func clickingAnUntaggedRowSelectsNothing() {
        let selection = One<String>("apple")
        let screen = Screen {
            List(selection: selection.binding) {
                Text("Fruit")
                Text("apple").tag("apple")
                Text("pear").tag("pear")
            }
        }
        screen.frame()
        screen.click(line: 0)
        #expect(selection.value == "apple")
        screen.click(line: 2)
        #expect(selection.value == "pear")
    }

    @Test func forEachRowsAreTaggedWithTheirIDs() {
        let selection = One<Int>()
        let screen = Screen {
            List(selection: selection.binding) {
                Text("Rows")
                ForEach(fewRows) { Text("row \($0.id)") }
            }
        }
        screen.frame()
        screen.press(.down)
        #expect(selection.value == 0)
        screen.press(.end)
        #expect(selection.value == 2)
        #expect(screen.frame()[3] == "▸ row 2")
        screen.click(line: 2)
        #expect(selection.value == 1)
    }

    // As in SwiftUI, a tag on a ForEach's row stands for the row instead of
    // its id.
    @Test func aTagOnAForEachRowReplacesItsID() {
        let selection = One<String>()
        let screen = Screen {
            List(selection: selection.binding) {
                ForEach(fewRows) { Text("row \($0.id)").tag("r\($0.id)") }
            }
        }
        screen.frame()
        screen.press(.down)
        screen.press(.down)
        #expect(selection.value == "r1")
    }

    @Test func aTagOfAnotherTypeLeavesTheRowUnselectable() {
        let selection = One<Int>()
        let screen = Screen {
            List(selection: selection.binding) {
                Text("named").tag("name")
                Text("numbered").tag(7)
            }
        }
        screen.frame()
        screen.press(.up)
        #expect(selection.value == 7)
        screen.press(.up)
        #expect(selection.value == 7)
    }

    // MARK: Several selected

    // macOS's list: an arrow moves the selection, Shift+arrow extends it
    // from where it started.
    @Test func anArrowSelectsOneRowAndShiftArrowExtends() {
        let selection = Several<Int>()
        let screen = Screen(height: 12) {
            List(manyRows, selection: selection.binding) { Text("row \($0.id)") }
        }
        screen.frame()
        #expect(screen.press(.down))
        #expect(selection.values == [0])
        screen.press(.down)
        #expect(selection.values == [1])
        #expect(screen.press(.down, .shift))
        screen.press(.down, .shift)
        #expect(selection.values == [1, 2, 3])
        screen.press(.up, .shift)
        #expect(selection.values == [1, 2], "going back toward the anchor gives up the row left")
        screen.press(.up)
        #expect(selection.values == [1], "a plain arrow selects one row again")
        screen.press(.end, .shift)
        #expect(selection.values == Set(1...9))
        screen.press(.home)
        #expect(selection.values == [0])
    }

    @Test func spaceTogglesTheRowUnderTheCursorAndCtrlArrowMovesOnlyTheCursor() {
        let selection = Several<Int>()
        let screen = Screen(height: 12) {
            List(manyRows, selection: selection.binding) { Text("row \($0.id)") }
        }
        screen.frame()
        screen.press(.down)
        #expect(screen.press(.down, .ctrl))
        screen.press(.down, .ctrl)
        #expect(selection.values == [0], "Ctrl+arrow moves the cursor and leaves the selection")
        let drawn = screen.frame()
        #expect(drawn[2] == "▸ row 2")
        #expect(screen.isHighlighted(line: 0))
        #expect(!screen.isHighlighted(line: 2))
        #expect(screen.press(.character(" ")))
        #expect(selection.values == [0, 2])
        screen.frame()
        #expect(screen.isHighlighted(line: 2))
        screen.press(.character(" "))
        #expect(selection.values == [0])
        screen.press(.character(" "))
        screen.press(.down, .shift)
        #expect(selection.values == [0, 2, 3], "a range from a toggled row keeps what was chosen before")
    }

    @Test func aClickSelectsOneRowCtrlClickTogglesAndShiftClickExtends() {
        let selection = Several<Int>([5])
        let screen = Screen(height: 12) {
            List(manyRows, selection: selection.binding) { Text("row \($0.id)") }
        }
        screen.frame()
        screen.click(line: 1)
        #expect(selection.values == [1])
        screen.click(line: 3, .ctrl)
        #expect(selection.values == [1, 3])
        screen.click(line: 5, .shift)
        #expect(selection.values == [1, 3, 4, 5], "the range runs from the row last clicked")
        #expect(screen.frame()[5] == "▸ row 5")
        screen.click(line: 1, .ctrl)
        #expect(selection.values == [3, 4, 5])
        #expect(screen.frame()[1] == "▸ row 1")
    }

    // With no cursor yet, the arrows start from the first selected row, as
    // they would from the row a single selection holds.
    @Test func withoutACursorTheArrowsStartAtTheFirstSelectedRow() {
        let selection = Several<Int>([4, 6])
        let screen = Screen(height: 12) {
            List(manyRows, selection: selection.binding) { Text("row \($0.id)") }
        }
        #expect(screen.frame()[4] == "▸ row 4")
        screen.press(.down)
        #expect(selection.values == [5])
        selection.values = []
        let empty = Screen(height: 12) {
            List(manyRows, selection: selection.binding) { Text("row \($0.id)") }
        }
        empty.frame()
        empty.press(.up)
        #expect(selection.values == [9])
    }

    @Test func builderRowsTakeASetSelectionByTag() {
        let selection = Several<String>()
        let screen = Screen {
            List(selection: selection.binding) {
                Text("Fruit")
                Text("apple").tag("apple")
                Text("pear").tag("pear")
            }
        }
        screen.frame()
        screen.press(.down)
        screen.press(.down, .shift)
        #expect(selection.values == ["apple", "pear"])
        screen.click(line: 0, .ctrl)
        #expect(selection.values == ["apple", "pear"], "an untagged row cannot be chosen")
    }

    // MARK: One selected, as before

    @Test func aSingleSelectionLeavesSpaceAndModifiedArrowsToItsContainer() {
        let selection = One<Int>(2)
        let screen = Screen(height: 12) {
            List(manyRows, selection: selection.binding) { Text("row \($0.id)") }
        }
        let initial = screen.frame()
        #expect(!screen.press(.character(" ")))
        #expect(!screen.press(.down, .shift))
        #expect(!screen.press(.down, .ctrl))
        #expect(selection.value == 2)
        #expect(screen.frame() == initial)
        screen.click(line: 4, .ctrl)
        #expect(selection.value == 4, "a click selects its row, whatever is held")
    }

    // MARK: Table

    @Test func aTableTakesASetSelection() {
        let selection = Several<Int>()
        let screen = Screen(height: 8) {
            Table(fewRows, selection: selection.binding,
                  columns: [TableColumn("Row") { "row \($0.id)" }], showHeader: false)
        }
        screen.frame()
        screen.press(.down)
        screen.press(.down, .shift)
        #expect(selection.values == [0, 1])
        screen.click(line: 2, .ctrl)
        #expect(selection.values == [0, 1, 2])
        screen.frame()
        #expect(screen.isHighlighted(line: 2))
    }
}
