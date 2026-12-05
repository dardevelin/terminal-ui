import Testing
@testable import TerminalUI

// SwiftUI's `DisclosureGroup(_:content:)` and `DisclosureGroup(content:label:)`
// take no binding: the group keeps whether it is open in state of its own and
// starts closed. Each group folds on its own, the state lasts as long as the
// group's place in the tree, and a key or a click flips it as it flips a
// group bound to the app's state.

@MainActor
private struct Harness<V: TerminalView> {
    let engine = FocusEngine()
    let graph = AttributeGraph()
    let view: () -> V

    /// Rebuilds from a fresh view value and draws, as a frame does after a
    /// parent's body runs again, and returns the rows.
    @discardableResult
    func frame() -> [String] {
        GraphContext.$currentFocusEngine.withValue(engine) { graph.update(from: view()) }
        var buffer = CellBuffer(width: 30, height: 8)
        let rect = Rect(x: 0, y: 0, width: 30, height: 8)
        Layout.measureAndPlace(graph: graph.root!, in: rect)
        GraphRenderer.render(graph.root!, into: &buffer, context: RenderContext(rect: rect))
        engine.rebuildIndex(root: graph.root!)
        if engine.keyboardFocusID == nil { engine.focusNext() }
        return buffer.rowTexts
    }

    func press(_ key: Key) {
        _ = engine.routeKeyEvent(KeyEvent(key: key), root: graph.root)
    }

    func click(x: Int, y: Int) {
        engine.handleMouseClick(x: x, y: y, root: graph.root)
    }
}

@Suite("A disclosure group with no binding keeps its own expansion")
@MainActor
struct DisclosureGroupOwnStateTests {

    @Test func aTitledGroupStartsClosed() {
        let harness = Harness {
            VStack(spacing: 0) {
                DisclosureGroup("Notes") { Text("hidden note") }
                Text("below")
            }
        }
        let rows = harness.frame()
        #expect(rows[0] == "▸ Notes", "\(rows)")
        #expect(rows[1] == "below", "closed, the content takes no rows")
    }

    @Test func enterOpensItAndTheStateOutlivesTheNextFrame() {
        let harness = Harness {
            DisclosureGroup("Notes") { Text("hidden note") }
        }
        harness.frame()
        harness.press(.enter)
        var rows = harness.frame()
        #expect(rows[0] == "▾ Notes", "\(rows)")
        #expect(rows[1] == "hidden note")
        // A parent body running again builds a new group value; the
        // expansion is the node's, so it stays open.
        rows = harness.frame()
        #expect(rows[1] == "hidden note", "\(rows)")
        harness.press(.character(" "))
        rows = harness.frame()
        #expect(rows[0] == "▸ Notes", "\(rows)")
    }

    @Test func arrowsOpenAndCloseIt() {
        let harness = Harness {
            DisclosureGroup("Notes") { Text("hidden note") }
        }
        harness.frame()
        harness.press(.right)
        #expect(harness.frame()[1] == "hidden note")
        harness.press(.left)
        #expect(harness.frame()[0] == "▸ Notes")
    }

    @Test func aClickOnTheLabelFlipsIt() {
        let harness = Harness {
            DisclosureGroup("Notes") { Text("hidden note") }
        }
        harness.frame()
        harness.click(x: 3, y: 0)
        #expect(harness.frame()[1] == "hidden note")
        harness.click(x: 20, y: 0)
        #expect(harness.frame()[0] == "▸ Notes", "a click anywhere along the row folds it")
    }

    @Test func eachGroupFoldsOnItsOwn() {
        let harness = Harness {
            VStack(spacing: 0) {
                DisclosureGroup("First") { Text("first body") }
                DisclosureGroup("Second") { Text("second body") }
            }
        }
        harness.frame()
        harness.engine.focusNext()
        harness.press(.enter)
        let rows = harness.frame()
        #expect(rows[0] == "▸ First", "\(rows)")
        #expect(rows[1] == "▾ Second")
        #expect(rows[2] == "second body")
    }

    @Test func groupsMadeByOneForEachFoldOnTheirOwn() {
        let harness = Harness {
            VStack(spacing: 0) {
                ForEach(["a", "b"], id: \.self) { name in
                    DisclosureGroup(name) { Text("\(name) body") }
                }
            }
        }
        harness.frame()
        harness.press(.enter)
        let rows = harness.frame()
        #expect(rows[0] == "▾ a", "\(rows)")
        #expect(rows[1] == "a body")
        #expect(rows[2] == "▸ b")
    }

    @Test func aViewLabelTakesTheSameState() {
        let harness = Harness {
            DisclosureGroup {
                Text("hidden note")
            } label: {
                HStack(spacing: 1) {
                    Text("Notes")
                    Text("(1)")
                }
            }
        }
        #expect(harness.frame()[0] == "▸ Notes (1)")
        harness.press(.enter)
        #expect(harness.frame()[1] == "hidden note")
    }

    @Test func aGroupTheGraphHasNotEvaluatedReadsClosed() {
        let group = DisclosureGroup("Notes") { Text("hidden note") }
        #expect(!group.isExpanded.get())
    }
}
