import Testing
@testable import TerminalUI

// Whether a control is enabled, only read, or in a scope was known from the
// last frame drawn, or from the last time its own modifiers ran. The runtime
// chooses the first focus before it has drawn anything, and skips the body
// of a view whose inputs are unchanged, so focus went to a disabled control
// and a control enabled again stayed dead. The index walk, which every frame
// takes over the whole tree, now works all three out.

/// A composite whose inputs never change: the graph skips its body.
private struct Pressable: TerminalView {
    let title: String
    let presses: PressCount
    var body: some TerminalView {
        Text(title).focusable().onKeyPress { _ in
            MainActor.assumeIsolated { presses.increment() }
            return .handled
        }
    }

    static func == (lhs: Pressable, rhs: Pressable) -> Bool { lhs.title == rhs.title }
}
extension Pressable: Equatable {}

private final class Flag { var isOn: Bool; init(_ isOn: Bool) { self.isOn = isOn } }

@Suite("Focus reads the tree it is in")
@MainActor
struct FocusFollowsTheTreeTests {

    // MARK: Disabled controls

    @Test func aControlEnabledAgainTakesKeys() {
        let presses = PressCount()
        let isDisabled = Flag(true)
        let screen = KeyScreen { VStack { Pressable(title: "Go", presses: presses).disabled(isDisabled.isOn) } }
        isDisabled.isOn = false
        screen.frame()
        screen.tab()
        #expect(screen.press(.enter))
        #expect(presses.count == 1)
    }

    @Test func aControlDisabledLaterTakesNone() {
        let presses = PressCount()
        let isDisabled = Flag(false)
        let screen = KeyScreen { VStack { Pressable(title: "Go", presses: presses).disabled(isDisabled.isOn) } }
        screen.tab()
        isDisabled.isOn = true
        screen.frame()
        screen.press(.enter)
        screen.engine.handleMouseClick(x: 0, y: 0, root: screen.graph.root!)
        #expect(presses.count == 0)
    }

    /// The runtime indexes a frame's graph before it draws it.
    @Test func theFirstFocusIsAnEnabledControl() {
        let graph = AttributeGraph()
        let engine = FocusEngine()
        GraphContext.$currentFocusEngine.withValue(engine) {
            _ = graph.update(from: VStack { Button("A") {}.disabled(); Button("B") {} })
        }
        engine.reindex(graph.root!)
        _ = drawn(graph)
        #expect(engine.focusedNode(in: graph.root)?.rect.y == 1)
    }

    @Test func aClickLeavesFocusOffADisabledControl() {
        let screen = PointerScreen(VStack { Button("A") {}; Button("B") {}.disabled() })
        #expect(screen.focused?.rect.y == 0)
        screen.click(2, 1)
        #expect(screen.focused?.rect.y == 0)
    }

    @Test func arrowsPassADisabledControl() {
        let screen = PointerScreen(VStack { Button("A") {}; Button("B") {}.disabled(); Button("C") {} })
        screen.engine.move(.down, root: screen.root)
        #expect(screen.focused?.rect.y == 2)
    }

    /// Taking focus away would send the next Enter to whatever came after a
    /// button that disables itself while it works.
    @Test func aControlDisabledWhileFocusedKeepsFocusAndTakesNoKeys() {
        let presses = PressCount()
        let isDisabled = Flag(false)
        let screen = KeyScreen {
            VStack {
                Pressable(title: "Load", presses: presses).disabled(isDisabled.isOn)
                Pressable(title: "Delete", presses: presses)
            }
        }
        screen.tab()
        let focused = screen.engine.keyboardFocusID
        isDisabled.isOn = true
        screen.frame()
        screen.press(.enter)
        #expect(screen.engine.keyboardFocusID == focused)
        #expect(presses.count == 0)
    }

    // MARK: Scopes

    /// A focusable that appears in a drained body is in the scope around it.
    @Test func aFocusableThatAppearsLaterIsInItsScope() {
        let isShown = Flag(false)
        let screen = KeyScreen {
            VStack {
                VStack {
                    Pressable(title: "one", presses: PressCount())
                    if isShown.isOn { Pressable(title: "two", presses: PressCount()) }
                }
                .focusScope("inner")
                Pressable(title: "outside", presses: PressCount())
            }
        }
        screen.tab()
        isShown.isOn = true
        screen.frame()
        screen.engine.move(.down, root: screen.graph.root!)
        #expect(screen.engine.focusedNode(in: screen.graph.root)?.rect.y == 1)
        screen.engine.move(.down, root: screen.graph.root!)
        #expect(screen.engine.focusedNode(in: screen.graph.root)?.rect.y == 1)
    }

    // MARK: Presentations

    /// A paste, like a key, stays in the dialog that has the keyboard.
    @Test func aPasteStaysInTheDialog() {
        let pastes = PressCount()
        let screen = PointerScreen(
            Text("base").modal(isPresented: true) { Text("dialog").focusable() }
                .onPaste { _ in MainActor.assumeIsolated { pastes.increment() } }
        )
        #expect(!screen.engine.routePasteEvent("text", root: screen.root))
        #expect(pastes.count == 0)
    }

    private func drawn(_ graph: AttributeGraph) -> CellBuffer {
        var buffer = CellBuffer(width: 20, height: 4)
        let rect = Rect(x: 0, y: 0, width: 20, height: 4)
        Layout.measureAndPlace(graph: graph.root!, in: rect)
        GraphRenderer.render(graph.root!, into: &buffer, context: RenderContext(rect: rect))
        return buffer
    }
}
