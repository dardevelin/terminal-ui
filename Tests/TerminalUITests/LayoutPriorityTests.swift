import Testing
@testable import TerminalUI

// `.layoutPriority(_:)`, as SwiftUI's: a stack too small for its children
// gives its space to the higher priorities first, keeping back only what
// the lower ones cannot do without. While every child has the same
// priority — none set is 0 for all — a stack divides its space exactly as
// it did before priorities existed.

private struct Status: TerminalView {
    var body: some TerminalView { Text("STATUS").layoutPriority(1) }
}

@Suite("layoutPriority gives a stack's space to higher priorities first")
@MainActor
struct LayoutPriorityTests {

    // MARK: - Equal priorities change nothing

    @Test(arguments: [0.0, 1.0, -2.5])
    func anHStackWithEqualPrioritiesIsDividedAsWithout(priority: Double) {
        let without = renderedBuffer(HStack(spacing: 1) {
            Text("a long label")
            Spacer()
            Text("tail").flexible(.horizontal, grow: 2)
            Text("end")
        }, width: 14, height: 3)
        let with = renderedBuffer(HStack(spacing: 1) {
            Text("a long label").layoutPriority(priority)
            Spacer().layoutPriority(priority)
            Text("tail").flexible(.horizontal, grow: 2).layoutPriority(priority)
            Text("end").layoutPriority(priority)
        }, width: 14, height: 3)
        #expect(with.rowTexts == without.rowTexts)
    }

    @Test(arguments: [0.0, 3.0])
    func aVStackWithEqualPrioritiesIsDividedAsWithout(priority: Double) {
        let without = renderedBuffer(VStack(spacing: 1) {
            Text("one\ntwo\nthree")
            Spacer()
            Text("foot")
        }.frame(height: 4), width: 8, height: 6)
        let with = renderedBuffer(VStack(spacing: 1) {
            Text("one\ntwo\nthree").layoutPriority(priority)
            Spacer().layoutPriority(priority)
            Text("foot").layoutPriority(priority)
        }.frame(height: 4), width: 8, height: 6)
        #expect(with.rowTexts == without.rowTexts)
    }

    // MARK: - A higher priority is served first

    @Test func aHigherPriorityKeepsItsWidthAndALowerOneWrapsInWhatIsLeft() {
        let without = renderedBuffer(HStack(spacing: 0) {
            Text("long label here")
            Text("STATUS")
        }, width: 12, height: 3)
        #expect(without.rowTexts == ["long label", "here", ""], "the label takes the row, the status is cut")

        let with = renderedBuffer(HStack(spacing: 0) {
            Text("long label here")
            Text("STATUS").layoutPriority(1)
        }, width: 12, height: 3)
        #expect(with.rowTexts == ["long  STATUS", "label", "here"])
    }

    @Test func theStackMeasuresTheHeightItsDivisionGives() {
        let graph = AttributeGraph()
        graph.update(from: HStack(spacing: 0) {
            Text("long label here")
            Text("STATUS").layoutPriority(1)
        })
        #expect(GraphMeasurer.measureHeight(graph.root!, proposedWidth: 12) == 3)
    }

    @Test func aPriorityIsReadThroughTheModifiersAndBodyAroundIt() {
        let buffer = renderedBuffer(HStack(spacing: 0) {
            Text("long label here")
            Status().padding(.leading, 1).foreground(.red)
        }, width: 12, height: 3)
        #expect(buffer.rowTexts == ["long  STATUS", "label", "here"])
    }

    @Test func aSpacerOfALowerPriorityTakesWhatTheOthersLeave() {
        let buffer = renderedBuffer(HStack(spacing: 0) {
            Text("a")
            Spacer()
            Text("b").layoutPriority(1)
        }, width: 5, height: 1)
        #expect(buffer.text(row: 0) == "a   b")
    }

    @Test func aFlexibleViewOfAHigherPriorityTakesAllButWhatOthersMustKeep() {
        let greedy = renderedBuffer(HStack(spacing: 0) {
            Text("abc").frame(maxWidth: .infinity).layoutPriority(1)
            Text("xyz")
        }, width: 5, height: 2)
        #expect(greedy.rowTexts == ["abc", ""], "a view with no fixed width keeps nothing back")

        let kept = renderedBuffer(HStack(spacing: 0) {
            Text("abc").frame(maxWidth: .infinity).layoutPriority(1)
            Text("xyz").fixedSize()
        }, width: 5, height: 2)
        #expect(kept.rowTexts == ["abxyz", "c"], "a fixed size is kept back for it")

        let framed = renderedBuffer(HStack(spacing: 0) {
            Text("abc").frame(maxWidth: .infinity).layoutPriority(1)
            Text("xyz").frame(width: 3)
        }, width: 5, height: 2)
        #expect(framed.rowTexts == ["abxyz", "c"], "so is a width it states")
    }

    @Test func gapsAreKeptBeforeAnyPriorityIsServed() {
        let buffer = renderedBuffer(HStack(spacing: 2) {
            Text("left side")
            Text("RIGHT").layoutPriority(1)
        }, width: 12, height: 2)
        #expect(buffer.rowTexts == ["left   RIGHT", "side"])
    }

    @Test func threePrioritiesAreServedInTurn() {
        let buffer = renderedBuffer(HStack(spacing: 0) {
            Text("aaaa").layoutPriority(1)
            Text("bbbb")
            Text("cccc").layoutPriority(2)
        }, width: 10, height: 2)
        #expect(buffer.rowTexts == ["aaaabbcccc", "    bb"])
    }

    @Test func aVStackKeepsAHigherPriorityRowAndCutsTheRest() {
        let without = renderedBuffer(VStack(spacing: 0) {
            Text("one\ntwo\nthree")
            Text("footer")
        }.frame(height: 2), width: 10, height: 3)
        #expect(without.rowTexts == ["one", "two", ""])

        let with = renderedBuffer(VStack(spacing: 0) {
            Text("one\ntwo\nthree")
            Text("footer").layoutPriority(1)
        }.frame(height: 2), width: 10, height: 3)
        #expect(with.rowTexts == ["one", "footer", ""])
    }
}
