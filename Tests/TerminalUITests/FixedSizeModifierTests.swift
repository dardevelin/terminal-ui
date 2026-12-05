import Testing
@testable import TerminalUI

// `.fixedSize()`, as SwiftUI's: on each fixed axis the view takes its ideal
// size whatever it is offered. A Text in a slot too narrow for it stays on
// one line and runs past the slot, instead of wrapping.

@Suite("fixedSize takes the ideal size on the fixed axes")
@MainActor
struct FixedSizeModifierTests {

    @Test func aTextInANarrowSlotRunsPastItInsteadOfWrapping() {
        let wrapped = renderedBuffer(VStack(spacing: 0) {
            Text("hello world")
        }.frame(width: 5), width: 20, height: 3)
        #expect(wrapped.rowTexts == ["hello", "world", ""])

        let fixed = renderedBuffer(VStack(spacing: 0) {
            Text("hello world").fixedSize()
            Text("next")
        }.frame(width: 5), width: 20, height: 3)
        #expect(fixed.rowTexts == ["hello world", "next", ""])
        #expect(fixed.clipRejectedWrites == 0, "what runs past the slot is drawn, not clipped")
    }

    @Test func itMeasuresAtItsIdealWidth() {
        let graph = AttributeGraph()
        graph.update(from: Text("hello world").fixedSize())
        #expect(GraphMeasurer.measureWidth(graph.root!) == 11)
        #expect(GraphMeasurer.measureHeight(graph.root!, proposedWidth: 5) == 1)
    }

    @Test func fixedOnlyAcrossItStillWrapsDown() {
        let graph = AttributeGraph()
        graph.update(from: Text("hello world").fixedSize(horizontal: false, vertical: true))
        #expect(GraphMeasurer.measureHeight(graph.root!, proposedWidth: 5) == 2)
    }

    @Test func fixedDownItTakesEveryRowAFrameWouldCut() {
        let cut = renderedBuffer(Text("a b c d").frame(height: 1), width: 3, height: 3)
        #expect(cut.rowTexts == ["a b", "", ""])

        let fixed = renderedBuffer(Text("a b c d").fixedSize(horizontal: false, vertical: true)
            .frame(height: 1), width: 3, height: 3)
        #expect(fixed.rowTexts == ["a b", "c d", ""])
    }

    @Test func aViewThatWouldFillTheRowTakesItsIdealWidthInstead() {
        let filling = renderedBuffer(HStack(spacing: 0) {
            Text("L").frame(maxWidth: .infinity)
            Text("R")
        }, width: 10, height: 1)
        #expect(filling.text(row: 0) == "L        R")

        let fixed = renderedBuffer(HStack(spacing: 0) {
            Text("L").frame(maxWidth: .infinity).fixedSize()
            Text("R")
        }, width: 10, height: 1)
        #expect(fixed.text(row: 0) == "LR")
    }

    @Test func onAnAxisItLeavesFreeItStillFills() {
        let buffer = renderedBuffer(HStack(spacing: 0) {
            Text("L").frame(maxWidth: .infinity).fixedSize(horizontal: false, vertical: true)
            Text("R")
        }, width: 10, height: 1)
        #expect(buffer.text(row: 0) == "L        R")
    }

    @Test func itIsClickedWhereItIsDrawn() {
        let taps = PressCount()
        let screen = PointerScreen(VStack(spacing: 0) {
            Text("hello world").fixedSize().onTapGesture { taps.increment() }
        }.frame(width: 5))
        screen.click(8, 0)
        #expect(taps.count == 1, "past the slot, where the text runs on")
        screen.click(15, 0)
        #expect(taps.count == 1, "past the text's own width")
    }
}
