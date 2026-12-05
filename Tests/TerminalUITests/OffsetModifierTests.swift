import Testing
@testable import TerminalUI

// `.offset(x:y:)`, as SwiftUI's: the view is drawn moved by whole cells, and
// nothing else moves with it — its slot stays where the stack put it, and
// so do its siblings. What the pointer and the focus ring reach is where
// the view is drawn.

@Suite("offset draws a view moved and leaves its slot")
@MainActor
struct OffsetModifierTests {

    @Test func theViewIsDrawnMovedAndItsSlotIsLeftBlank() {
        let buffer = renderedBuffer(VStack(spacing: 0) {
            Text("top")
            Text("moved").offset(x: 2, y: 1)
            Spacer()
        }, width: 12, height: 4)
        #expect(buffer.rowTexts == ["top", "", "  moved", ""])
    }

    @Test func itsSiblingsStayWhereTheyWere() {
        let buffer = renderedBuffer(HStack(spacing: 0) {
            Text("a").offset(x: 5)
            Text("b")
            Text("c")
        }, width: 10, height: 1)
        #expect(buffer.text(row: 0) == " bc  a")
    }

    @Test func aNegativeOffsetMovesItUp() {
        let buffer = renderedBuffer(VStack(spacing: 0) {
            Spacer().frame(height: 1)
            Text("x").offset(y: -1).padding(.leading, 3)
        }, width: 6, height: 2)
        #expect(buffer.rowTexts == ["   x", ""])
    }

    @Test func itTakesTheSizeOfWhatItMoves() {
        let graph = AttributeGraph()
        graph.update(from: Text("four").offset(x: 7, y: 3))
        #expect(GraphMeasurer.measureWidth(graph.root!) == 4)
        #expect(GraphMeasurer.measureHeight(graph.root!, proposedWidth: 10) == 1)
    }

    @Test func itDrawsPastTheFrameItWasGivenAsSwiftUIDoesAndNothingIsClipped() {
        // A frame, a padding and a stack around it do not cut it off: being
        // drawn outside its slot is what the offset asks for.
        let buffer = renderedBuffer(VStack(spacing: 0) {
            HStack(spacing: 0) {
                Text("wide").offset(x: 3)
            }
            .padding(.trailing, 1)
            .frame(width: 5)
        }, width: 10, height: 1)
        #expect(buffer.text(row: 0) == "   wide")
        #expect(buffer.clipRejectedWrites == 0)
    }

    @Test func aClickWhereItIsDrawnReachesItsTap() {
        let inner = PressCount()
        let outer = PressCount()
        let screen = PointerScreen(VStack(spacing: 0) {
            Text("in").onTapGesture { inner.increment() }.offset(x: 6)
            Text("out").offset(x: 10).onTapGesture { outer.increment() }
        })
        #expect(screen.rows.prefix(2) == ["      in", "          out"])
        screen.click(6, 0)
        screen.click(11, 1)
        #expect(inner.count == 1)
        #expect(outer.count == 1)
        screen.click(0, 0)
        screen.click(1, 1)
        #expect(inner.count == 1, "the slot it left takes no click")
        #expect(outer.count == 1, "a tap outside the offset is reached where the view is drawn")
    }

    @Test func aViewWhoseBodyIsMovedIsReachedWhereItIsDrawn() {
        struct Badge: TerminalView {
            var body: some TerminalView { Text("badge").offset(x: 4) }
        }
        let taps = PressCount()
        let screen = PointerScreen(Badge().onTapGesture { taps.increment() })
        screen.click(5, 0)
        #expect(taps.count == 1)
        screen.click(0, 0)
        #expect(taps.count == 1)
    }

    @Test func theProbeFindsItWhereItIsDrawn() {
        let screen = PointerScreen(HStack(spacing: 0) {
            Text("ab").offset(x: 4, y: 2)
        }.frame(width: 4, height: 1))
        #expect(screen.probedText(5, 2) == "ab")
        #expect(screen.probedText(0, 0) == nil)
    }

    @Test func theFocusRingAndAClickFollowAFocusableViewMoved() {
        let screen = PointerScreen(VStack(spacing: 0) {
            Text("first").focusable()
            Text("moved").focusable().offset(x: 8, y: 1)
            Spacer()
        })
        screen.click(1, 0)
        let first = screen.focused
        screen.click(1, 1)
        #expect(screen.focused === first, "the slot it left holds nothing focusable")
        screen.click(9, 2)
        #expect(screen.focused !== first)
        #expect(screen.focused?.rect == Rect(x: 8, y: 2, width: 20, height: 1),
                "the ring is drawn around the view where it is")
    }
}
