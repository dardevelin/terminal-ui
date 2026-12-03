import Observation
import Testing
@testable import TerminalUI

// Programmatic focus was reachable only through the runtime's FocusEngine.
// `@TerminalFocusState` is SwiftUI's `@FocusState`: reading it says whether
// the bound view holds keyboard focus, writing it moves focus there or
// away, and focus the user moves — Tab, a click — is written back to it.

/// Drives a view as the runtime's frame does: build, reindex focus (which
/// applies what a wrapper asked for), then run again the bodies that read
/// the focus that moved, before drawing.
@MainActor
private final class Screen<V: TerminalView> {
    let engine = FocusEngine()
    let graph = AttributeGraph()
    let view: () -> V
    let width = 30
    let height = 8
    private(set) var rows: [String] = []

    init(_ view: @escaping () -> V) {
        self.view = view
        frame()
    }

    func frame() {
        engine.clearHandlers()
        var environment = EnvironmentValues()
        environment.focusedID = engine.keyboardFocusID
        let rect = Rect(x: 0, y: 0, width: width, height: height)
        GraphContext.$currentEnvironment.withValue(environment) {
            GraphContext.$currentFocusEngine.withValue(engine) {
                graph.focusMoved(to: engine.keyboardFocusID)
                graph.update(from: view())
                engine.reindex(graph.root!)
            }
        }
        environment.focusedID = engine.keyboardFocusID
        var buffer = CellBuffer(width: width, height: height)
        GraphContext.$currentEnvironment.withValue(environment) {
            GraphContext.$currentFocusEngine.withValue(engine) {
                let focusStatesWritten = engine.takeFocusStateWrites()
                if graph.focusMoved(to: engine.keyboardFocusID) || focusStatesWritten {
                    graph.drain()
                    engine.rebuildIndex(root: graph.root!)
                    _ = engine.takeFocusStateWrites()
                }
                Layout.measureAndPlace(graph: graph.root!, in: rect)
                GraphRenderer.render(graph.root!, into: &buffer, context: RenderContext(rect: rect))
            }
        }
        rows = (0..<height).map { y in (0..<width).map { String(buffer[$0, y].character) }.joined() }
    }

    /// The label of the focused view: the text in the focused node's rect.
    var focusedLabel: String? {
        guard let node = engine.focusedNode(in: graph.root) else { return nil }
        let row = rows[node.rect.y]
        let start = row.index(row.startIndex, offsetBy: node.rect.x)
        let end = row.index(start, offsetBy: node.rect.width)
        return row[start..<end].trimmingCharacters(in: .whitespaces)
    }

    func tab() {
        engine.focusNext()
    }

    func press(_ key: Key) {
        _ = engine.routeKeyEvent(KeyEvent(key: key), root: graph.root)
    }

    func click(onRowContaining label: String) {
        let y = rows.firstIndex { $0.contains(label) }!
        let x = rows[y].distance(from: rows[y].startIndex, to: rows[y].range(of: label)!.lowerBound)
        engine.handleMouseClick(x: x, y: y, root: graph.root)
    }
}

/// The wrapper as the closures a body made see it, long after the body
/// returned: captured once, when the view appeared.
private final class Handle<Value> {
    var read: () -> Value = { fatalError("the view never appeared") }
    var write: (Value) -> Void = { _ in fatalError("the view never appeared") }
}

@Observable
private final class Shown {
    var field = true
}

private struct TwoRows: TerminalView {
    @TerminalFocusState var isFocused: Bool
    let handle: Handle<Bool>
    let shown: Shown

    var body: some TerminalView {
        VStack(alignment: .leading) {
            Text("other").focusable()
            if shown.field {
                Text("field").focusable().focused($isFocused)
            }
            Text(isFocused ? "state: in" : "state: out")
        }
        .onAppear {
            handle.read = { isFocused }
            handle.write = { isFocused = $0 }
        }
    }
}

private enum Field: Hashable {
    case name, email, password, missing
}

private struct SignUp: TerminalView {
    @TerminalFocusState var field: Field?
    let handle: Handle<Field?>
    let shown: Shown

    var body: some TerminalView {
        VStack(alignment: .leading) {
            row("name", .name, next: .email)
            row("email", .email, next: .password)
            if shown.field {
                row("password", .password, next: nil)
            }
        }
        .onAppear {
            handle.read = { field }
            handle.write = { field = $0 }
        }
    }

    // Return moves to the next field from the field's own key handler, as a
    // form does in SwiftUI with `.onSubmit { field = .email }`.
    private func row(_ label: String, _ value: Field, next: Field?) -> some TerminalView {
        Text(label)
            .focusable()
            .focused($field, equals: value)
            .onKeyPress { event in
                guard event.key == .enter else { return .ignored }
                field = next
                return .handled
            }
    }
}

/// A field a parent focuses: the child takes the parent's focus state as a
/// binding, as SwiftUI's `@FocusState.Binding`.
private struct NameField: TerminalView {
    @TerminalFocusState.Binding var isFocused: Bool
    let text: Binding<String>

    var body: some TerminalView {
        TextInput("Name: ", text: text).focused($isFocused)
    }
}

private struct Profile: TerminalView {
    @TerminalFocusState var editing: Bool
    @TerminalState var name = ""
    let handle: Handle<Bool>
    let typed: Handle<String>
    let locked: Bool

    var body: some TerminalView {
        VStack(alignment: .leading) {
            Text("menu").focusable()
            NameField(isFocused: $editing, text: $name).disabled(locked)
        }
        .onAppear {
            handle.read = { editing }
            handle.write = { editing = $0 }
            typed.read = { name }
        }
    }
}

@MainActor
struct FocusStateTests {

    @Test func writingTrueFocusesTheBoundViewOnTheNextFrame() {
        let handle = Handle<Bool>()
        let screen = Screen { TwoRows(handle: handle, shown: Shown()) }
        #expect(screen.focusedLabel == "other")
        #expect(handle.read() == false)

        handle.write(true)
        #expect(screen.focusedLabel == "other", "a write takes effect when the frame settles focus")
        screen.frame()
        #expect(screen.focusedLabel == "field")
        #expect(handle.read() == true)
        #expect(screen.rows.contains { $0.contains("state: in") })
    }

    @Test func writingFalseReleasesFocusAndNothingTakesItUntilTab() {
        let handle = Handle<Bool>()
        let screen = Screen { TwoRows(handle: handle, shown: Shown()) }
        handle.write(true)
        screen.frame()

        handle.write(false)
        screen.frame()
        #expect(screen.engine.keyboardFocusID == nil)
        #expect(handle.read() == false)
        screen.frame()
        #expect(screen.engine.keyboardFocusID == nil, "a released focus is not handed to the default")

        screen.tab()
        screen.frame()
        #expect(screen.focusedLabel == "other")
    }

    @Test func writingFalseWhereFocusIsNotLeavesItAlone() {
        let handle = Handle<Bool>()
        let screen = Screen { TwoRows(handle: handle, shown: Shown()) }
        handle.write(false)
        screen.frame()
        #expect(screen.focusedLabel == "other")
    }

    @Test func tabAndClickWriteTheFocusTheyMoveBack() {
        let handle = Handle<Bool>()
        let screen = Screen { TwoRows(handle: handle, shown: Shown()) }

        screen.tab()
        #expect(handle.read() == true, "a key later in the same batch sees where Tab moved focus")
        screen.frame()
        #expect(screen.rows.contains { $0.contains("state: in") })

        screen.click(onRowContaining: "other")
        #expect(handle.read() == false)
        screen.frame()
        #expect(screen.rows.contains { $0.contains("state: out") })

        screen.click(onRowContaining: "field")
        #expect(handle.read() == true)
    }

    @Test func returnFromAHandlerMovesThroughTheFieldsAndOffTheLast() {
        let handle = Handle<Field?>()
        let screen = Screen { SignUp(handle: handle, shown: Shown()) }
        #expect(handle.read() == .name, "the default focus is written to the wrapper")

        screen.press(.enter)
        #expect(handle.read() == .email)
        screen.frame()
        #expect(screen.focusedLabel == "email")

        screen.press(.enter)
        screen.frame()
        #expect(screen.focusedLabel == "password")
        #expect(handle.read() == .password)

        screen.press(.enter)
        screen.frame()
        #expect(screen.engine.keyboardFocusID == nil)
        #expect(handle.read() == nil)
    }

    @Test func writingAValueFocusesTheFieldBoundToIt() {
        let handle = Handle<Field?>()
        let screen = Screen { SignUp(handle: handle, shown: Shown()) }
        handle.write(.password)
        screen.frame()
        #expect(screen.focusedLabel == "password")
        handle.write(.name)
        screen.frame()
        #expect(screen.focusedLabel == "name")
        handle.write(nil)
        screen.frame()
        #expect(screen.engine.keyboardFocusID == nil)
    }

    @Test func aValueNoViewIsBoundToFallsBackToWhereFocusIs() {
        let handle = Handle<Field?>()
        let screen = Screen { SignUp(handle: handle, shown: Shown()) }
        handle.write(.missing)
        screen.frame()
        #expect(screen.focusedLabel == "name")
        #expect(handle.read() == .name)
    }

    @Test func aFocusedViewThatLeavesClearsTheValue() {
        let handle = Handle<Bool>()
        let shown = Shown()
        let screen = Screen { TwoRows(handle: handle, shown: shown) }
        handle.write(true)
        screen.frame()
        #expect(handle.read() == true)

        shown.field = false
        screen.frame()
        #expect(handle.read() == false)
        #expect(screen.rows.contains { $0.contains("state: out") })
    }

    @Test func aFocusedFieldThatLeavesClearsTheEqualsValue() {
        let handle = Handle<Field?>()
        let shown = Shown()
        let screen = Screen { SignUp(handle: handle, shown: shown) }
        handle.write(.password)
        screen.frame()
        #expect(handle.read() == .password)

        shown.field = false
        screen.frame()
        #expect(screen.focusedLabel == "name", "focus falls to the default")
        #expect(handle.read() == .name)
    }

    @Test func focusCanBeAskedForAViewTheSameChangeBrings() {
        let handle = Handle<Bool>()
        let shown = Shown()
        shown.field = false
        let screen = Screen { TwoRows(handle: handle, shown: shown) }
        shown.field = true
        handle.write(true)
        screen.frame()
        #expect(screen.focusedLabel == "field")
        #expect(handle.read() == true)
    }

    @Test func aKeyLaterInTheBatchGoesWhereAWriteSentFocus() {
        let handle = Handle<Field?>()
        let screen = Screen { SignUp(handle: handle, shown: Shown()) }
        screen.press(.enter)
        // The runtime settles before each key of a batch; nothing here asks
        // for a graph update, so focus moves on the index the last frame left.
        InputSettling().settle(screen.graph, for: screen.engine) { SignUp(handle: handle, shown: Shown()) }
        #expect(screen.focusedLabel == "email")
    }

    @Test func focusableFalseTakesTheViewOutOfTheTabOrder() {
        let shown = Shown()
        let screen = Screen {
            VStack {
                Text("first").focusable(!shown.field)
                Text("second").focusable()
            }
        }
        #expect(screen.focusedLabel == "second")
        shown.field = false
        screen.frame()
        screen.tab()
        screen.frame()
        #expect(screen.focusedLabel == "first")
    }

    @Test func aChildViewFocusesThroughTheParentsBinding() {
        let handle = Handle<Bool>()
        let typed = Handle<String>()
        let screen = Screen { Profile(handle: handle, typed: typed, locked: false) }
        handle.write(true)
        screen.frame()
        #expect(handle.read() == true)
        screen.press(.character("A"))
        screen.press(.character("l"))
        screen.frame()
        #expect(typed.read() == "Al", "keys go to the text field the write focused")
    }

    @Test func aDisabledViewIsNotFocusedByAWrite() {
        let handle = Handle<Bool>()
        let typed = Handle<String>()
        let screen = Screen { Profile(handle: handle, typed: typed, locked: true) }
        handle.write(true)
        screen.frame()
        #expect(screen.focusedLabel == "menu")
        #expect(handle.read() == false)
    }
}
