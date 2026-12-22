import Testing
@testable import TerminalUI

// An update in place took part of what the new view said and dropped the
// rest: a stack kept its first spacing, padding its first size, a BufferView
// its first buffer. Nothing failed, the screen was just wrong. So most of
// these compare a graph updated from one view to another with a graph built
// from the second: however a view was reached, it draws the same.

@Suite("A changed view draws as if built that way")
@MainActor
struct ChangedViewTests {

    private func draw(_ graph: AttributeGraph, width: Int = 24, height: Int = 9) -> [String] {
        var buffer = CellBuffer(width: width, height: height)
        let context = RenderContext(rect: Rect(x: 0, y: 0, width: width, height: height))
        Layout.measureAndPlace(graph: graph.root!, in: context.rect)
        GraphRenderer.render(graph.root!, into: &buffer, context: context)
        return (0..<height).map(buffer.screenText(row:))
    }

    /// Draws `build(first)`, updates to `build(second)`, and expects what a
    /// graph that began there draws.
    private func expectSame<Value, Content: TerminalView>(
        _ first: Value, _ second: Value, sourceLocation: SourceLocation = #_sourceLocation,
        @TerminalViewBuilder _ build: (Value) -> Content
    ) {
        let updated = AttributeGraph()
        updated.update(from: build(first))
        _ = draw(updated)
        updated.update(from: build(second))
        let fresh = AttributeGraph()
        fresh.update(from: build(second))
        #expect(draw(updated) == draw(fresh), sourceLocation: sourceLocation)
    }

    private let long = "one two three four five six seven eight nine ten"

    // MARK: Stacks

    @Test func aStackTakesItsNewSpacing() {
        expectSame(0, 2) { spacing in VStack(spacing: spacing) { Text("a"); Text("b") } }
        expectSame(0, 2) { spacing in HStack(spacing: spacing) { Text("a"); Text("b") } }
        expectSame(0, 2) { spacing in VStack { VStack(spacing: spacing) { Text("a"); Text("b") }.border(); Text("c") } }
    }

    @Test func aStackTakesItsNewAlignment() {
        expectSame(HorizontalAlignment.leading, .trailing) { alignment in
            VStack(alignment: alignment) { Text("wide enough"); Text("b") }
        }
        expectSame(VerticalAlignment.top, .bottom) { alignment in
            HStack(alignment: alignment) { Text("a\nb\nc"); Text("d") }
        }
        expectSame(Alignment.topLeading, .bottomTrailing) { alignment in
            ZStack(alignment: alignment) { Text("aaaa\nbbbb\ncccc"); Text("d") }
        }
    }

    // MARK: Modifiers

    @Test func aModifierThatSizesTakesItsNewSize() {
        expectSame(0, 2) { inset in VStack { Text("a").padding(inset); Text("b") } }
        expectSame(1, 3) { height in VStack { Text("a").frame(height: height); Text("b") } }
        expectSame(1, 3) { height in VStack { Text("a").frame(minHeight: .fixed(height)); Text("b") } }
        expectSame(BorderEdges.leading, .all) { edges in
            VStack { Text("a").border(edges: edges); Text("b") }
        }
        expectSame(false, true) { fixed in
            VStack { Text(long).fixedSize(horizontal: fixed, vertical: false); Text("b") }
        }
    }

    /// The text below keeps its own size, measured under the environment.
    @Test func anEnvironmentThatSizesTextIsMeasuredAgain() {
        expectSame(1, nil) { (limit: Int?) in VStack { Text(long).lineLimit(limit); Text("b") } }
        expectSame(1, nil) { (limit: Int?) in
            VStack { VStack { Text(long) }.border().lineLimit(limit); Text("b") }
        }
        expectSame(TextWrapMode.none, .wrap) { mode in VStack { Text(long).wrap(mode); Text("b") } }
    }

    // MARK: Leaves

    @Test func aBufferViewShowsItsNewBuffer() {
        func buffer(_ character: Character, width: Int, height: Int = 1) -> CellBuffer {
            var buffer = CellBuffer(width: width, height: height)
            for y in 0..<height { for x in 0..<width { buffer[x, y] = Cell(character: character, style: .plain) } }
            return buffer
        }
        expectSame(buffer("A", width: 3), buffer("B", width: 3)) { BufferView($0) }
        expectSame(buffer("A", width: 3), buffer("B", width: 5, height: 3)) { cells in
            VStack { BufferView(cells); Text("below") }
        }
    }

    // MARK: Containers that become another container

    @Test func aScrollViewTakesItsNewAxes() {
        expectSame(ScrollAxis.vertical, .horizontal) { axes in
            ScrollView(axes) { Text(long) }.frame(width: 12, height: 3)
        }
    }

    @Test func aSplitCollapsedToOnePaneDrawsThatPane() {
        let two = SplitNode.split(axis: .horizontal, children: [.leaf(Text("left")), .leaf(Text("right"))],
                                  ratios: [0.5, 0.5])
        let one = SplitNode.leaf(Text("only"))
        func framed(_ root: SplitNode) -> some TerminalView {
            SplitView(state: SplitState(root: root)).frame(height: 3)
        }
        expectSame(two, one, framed)
        expectSame(one, two, framed)
        expectSame(one, .leaf(HStack { Text("a"); Text("b") }), framed)
        expectSame(one, .leaf(Divider()), framed)
        expectSame(two, .split(axis: .horizontal, children: [.leaf(Divider()), .leaf(Spacer())],
                               ratios: [0.5, 0.5]), framed)
    }

    // MARK: Presented content

    /// Building runs bodies, `onAppear` and tasks, so what is already there
    /// is updated and never built a second time.
    @Test func contentOverAViewAppearsOnce() {
        final class Count { var appeared = 0 }
        func updates<Content: TerminalView>(_ build: (Int, Count) -> Content) -> Int {
            let graph = AttributeGraph()
            let count = Count()
            for value in 0..<3 { graph.update(from: build(value, count)) }
            return count.appeared
        }
        #expect(updates { value, count in
            Text("\(value)").overlay { Text("x").onAppear { count.appeared += 1 } }
        } == 1)
        #expect(updates { value, count in
            Text("\(value)").backgroundView { Text("x").onAppear { count.appeared += 1 } }
        } == 1)
        #expect(updates { value, count in
            Text("\(value)").modal(isPresented: true) { Text("x").onAppear { count.appeared += 1 } }
        } == 1)
    }

    /// A dismissed modal leaves, and one presented again appears again.
    @Test func aModalPresentedAgainAppearsAgain() {
        final class Count { var appeared = 0; var disappeared = 0 }
        let graph = AttributeGraph()
        let count = Count()
        for isPresented in [true, true, false, true] {
            graph.update(from: Text("base").modal(isPresented: isPresented) {
                Text("x").onAppear { count.appeared += 1 }.onDisappear { count.disappeared += 1 }
            })
        }
        #expect(count.appeared == 2)
        #expect(count.disappeared == 1)
    }
}
