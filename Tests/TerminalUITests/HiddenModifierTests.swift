import Testing
@testable import TerminalUI

// `.hidden()`, as SwiftUI's: the view keeps the space it would take and
// shows nothing in it, and the pointer and focus pass it by as if it were
// not there.

@Suite("hidden keeps a view's space and nothing else")
@MainActor
struct HiddenModifierTests {

    @Test func itKeepsItsSpaceAndDrawsNothing() {
        let buffer = renderedBuffer(VStack(spacing: 0) {
            Text("one")
            Text("two").border().hidden()
            Text("four")
        }, width: 10, height: 6)
        #expect(buffer.rowTexts == ["one", "", "", "", "four", ""])
    }

    @Test func itsSiblingsSitWhereTheyWouldBesideIt() {
        let buffer = renderedBuffer(HStack(spacing: 1) {
            Text("ab").hidden()
            Text("cd")
        }, width: 10, height: 1)
        #expect(buffer.text(row: 0) == "   cd")
    }

    @Test func itMeasuresAsTheViewItHides() {
        let graph = AttributeGraph()
        graph.update(from: Text("a longer line").padding(1).hidden())
        #expect(GraphMeasurer.measureWidth(graph.root!) == 15)
        #expect(GraphMeasurer.measureHeight(graph.root!, proposedWidth: 20) == 3)
    }

    @Test func itTakesNoClickInsideOrAroundIt() {
        let inside = PressCount()
        let around = PressCount()
        let screen = PointerScreen(VStack(spacing: 0) {
            Text("inside").onTapGesture { inside.increment() }.hidden()
            Text("around").hidden().onTapGesture { around.increment() }
        })
        screen.click(1, 0)
        screen.click(1, 1)
        #expect(inside.count == 0)
        #expect(around.count == 0)
        #expect(screen.probedText(1, 0) == nil)
    }

    @Test func aClickReachesTheViewUnderIt() {
        let under = PressCount()
        let over = PressCount()
        let screen = PointerScreen(ZStack {
            Text("under").onTapGesture { under.increment() }
            Text("over").onTapGesture { over.increment() }.hidden()
        })
        #expect(screen.rows.first == "under")
        screen.click(1, 0)
        #expect(under.count == 1)
        #expect(over.count == 0)
    }

    @Test func tabPassesItBy() {
        let screen = PointerScreen(VStack(spacing: 0) {
            Text("first").focusable()
            Text("hidden").focusable().hidden()
            Text("last").focusable()
        })
        screen.engine.focusDefault()
        #expect(screen.focusedText == "first")
        screen.tab()
        #expect(screen.focusedText == "last")
        screen.tab()
        #expect(screen.focusedText == "first")
    }

    @Test func aClickOnItFocusesNothing() {
        let screen = PointerScreen(VStack(spacing: 0) {
            Text("first").focusable()
            Text("hidden").focusable().hidden()
        })
        screen.click(1, 0)
        screen.click(1, 1)
        #expect(screen.focusedText == "first")
    }

    @Test func nothingInItIsFocusedFirst() {
        let screen = PointerScreen(VStack(spacing: 0) {
            Text("hidden").focusable().hidden()
            Text("shown").focusable()
        })
        screen.engine.focusDefault()
        #expect(screen.focusedText == "shown")
    }
}
