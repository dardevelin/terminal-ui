import Testing
@testable import TerminalUI

// SwiftUI's `Spacer(minLength:)` keeps a gap between what it separates however
// little room the stack has. Here the length is a count of cells, as
// `.frame` and `.padding` take, and it holds along the stack's axis only: in
// what a stack measures, and in what the stack hands out when it lays out.

@MainActor
private func rows(_ view: some TerminalView, width: Int, height: Int) -> [String] {
    renderedBuffer(view, width: width, height: height).rowTexts
}

@MainActor
private func measured(_ view: some TerminalView) -> (width: Int, height: Int) {
    let graph = AttributeGraph()
    graph.update(from: view)
    let root = graph.root!
    return (GraphMeasurer.measureWidth(root), GraphMeasurer.measureHeight(root, proposedWidth: 80))
}

@Suite("Spacer — minimum length")
@MainActor
struct SpacerMinLengthTests {

    @Test("a squeezed HStack keeps the spacer's minimum between its children")
    func hstackSqueezed() {
        let drawn = rows(HStack {
            Text("left")
            Spacer(minLength: 3)
            Text("right")
        }, width: 10, height: 1)

        #expect(drawn == ["left   rig"], "three blank columns, then what still fits")
    }

    @Test("with room to spare the spacer still pushes to the edge")
    func hstackRoomy() {
        let drawn = rows(HStack {
            Text("left")
            Spacer(minLength: 3)
            Text("right")
        }, width: 20, height: 1)

        #expect(drawn == ["left           right"])
    }

    @Test("a squeezed VStack keeps the spacer's minimum between its children")
    func vstackSqueezed() {
        let drawn = rows(VStack {
            Text("top")
            Spacer(minLength: 2)
            Text("middle")
            Text("bottom")
        }, width: 8, height: 4)

        #expect(drawn == ["top", "", "", "middle"], "two blank rows, then what still fits")
    }

    @Test("a nil minimum squeezes to nothing, as Spacer() always has")
    func nilMinimum() {
        let explicit = rows(HStack {
            Text("left")
            Spacer(minLength: nil)
            Text("right")
        }, width: 9, height: 1)
        let plain = rows(HStack {
            Text("left")
            Spacer()
            Text("right")
        }, width: 9, height: 1)

        #expect(explicit == ["leftright"])
        #expect(explicit == plain)
    }

    @Test("spacers share what is left, the one with a minimum never below it")
    func sharesBeyondMinimum() {
        // Twelve columns between the texts: equal shares would be six each,
        // so the minimum of eight takes eight and the other the four left.
        let drawn = rows(HStack {
            Text("a")
            Spacer(minLength: 8)
            Text("b")
            Spacer()
            Text("c")
        }, width: 15, height: 1)

        #expect(drawn == ["a        b    c"])
    }

    @Test("spacers with room for their minimums share the space equally")
    func equalWhenRoomy() {
        let drawn = rows(HStack {
            Text("a")
            Spacer(minLength: 2)
            Text("b")
            Spacer()
            Text("c")
        }, width: 15, height: 1)

        #expect(drawn == ["a      b      c"])
    }

    @Test("an HStack measures its spacer's minimum along its width, not its height")
    func hstackMeasures() {
        let size = measured(HStack {
            Text("ab")
            Spacer(minLength: 4)
            Text("cd")
        })

        #expect(size.width == 8)
        #expect(size.height == 1)
    }

    @Test("a VStack measures its spacer's minimum along its height, not its width")
    func vstackMeasures() {
        let size = measured(VStack {
            Text("ab")
            Spacer(minLength: 4)
            Text("cd")
        })

        #expect(size.width == 2)
        #expect(size.height == 6)
    }

    @Test("a nil minimum measures as Spacer() does")
    func nilMeasures() {
        let explicit = measured(VStack { Text("ab"); Spacer(minLength: nil); Text("cd") })
        let plain = measured(VStack { Text("ab"); Spacer(); Text("cd") })
        #expect(explicit == plain)
    }

    @Test("a changed minimum is laid out again")
    func changedMinimum() {
        let graph = AttributeGraph()
        func draw(_ minimum: Int) -> String {
            var buffer = CellBuffer(width: 12, height: 1)
            let rect = Rect(x: 0, y: 0, width: 12, height: 1)
            graph.update(from: HStack {
                Text("left")
                Spacer(minLength: minimum)
                Text("right")
            })
            Layout.measureAndPlace(graph: graph.root!, in: rect)
            GraphRenderer.render(graph.root!, into: &buffer, context: RenderContext(rect: rect))
            return buffer.text(row: 0)
        }

        #expect(draw(1) == "left   right")
        #expect(draw(5) == "left     rig")
    }
}
