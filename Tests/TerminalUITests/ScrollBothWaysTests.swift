import Testing
@testable import TerminalUI

// A scroll view took one axis, so content larger than the viewport both ways —
// a wide table, a map, a log of long lines — could be read along one and was
// clipped along the other. SwiftUI's takes an `Axis.Set`:
// `ScrollView([.horizontal, .vertical])` lays its content out at its natural
// size and scrolls it either way.

/// Twelve lines of thirty columns: a letter for the line, then `0`…`9` and
/// `a`…`s`, so a slice of it says which line and column it starts at.
private let lines = (0..<12).map { line in
    String(Character(Unicode.Scalar(UInt8(65 + line)))) + "0123456789abcdefghijklmnopqrs"
}

private struct Sheet: TerminalView {
    var axes: Axis.Set = [.horizontal, .vertical]
    var showsIndicators = true

    var body: some TerminalView {
        ScrollView(axes, showsIndicators: showsIndicators) {
            VStack(spacing: 0) {
                ForEachWithID(lines, id: \.self) { Text($0) }
            }
        }
    }
}

/// Twenty rows of ten cells, each tagged `row * 100 + column` and drawn as
/// `rRRcC`, five wide with a gap: a row runs 59 columns.
private struct Grid: TerminalView {
    var body: some TerminalView {
        ScrollView([.horizontal, .vertical]) {
            VStack(spacing: 0) {
                ForEachWithID(Array(0..<20), id: \.self) { row in
                    HStack(spacing: 1) {
                        ForEachWithID(Array(0..<10), id: \.self) { column in
                            Text("r\(row < 10 ? "0" : "")\(row)c\(column)").id(row * 100 + column)
                        }
                    }
                }
            }
        }
        .scrollIndicators(.hidden)
    }
}

@MainActor
private final class Screen<Content: TerminalView> {
    let graph = AttributeGraph()
    let engine = FocusEngine()
    let width: Int
    let height: Int
    var view: Content

    init(width: Int = 10, height: Int = 5, _ view: Content) {
        self.width = width
        self.height = height
        self.view = view
    }

    /// One frame as the runtime draws it: update, the scroll passes, render,
    /// and the visibility report.
    @discardableResult
    func draw(focus: NodeID? = nil) -> [String] {
        var buffer = CellBuffer(width: width, height: height)
        let rect = Rect(x: 0, y: 0, width: width, height: height)
        var environment = EnvironmentValues()
        environment.terminalSize = TerminalSize(cols: width, rows: height)
        engine.clearHandlers()
        GraphContext.$currentFocusEngine.withValue(engine) {
            GraphContext.$currentEnvironment.withValue(environment) {
                GraphContext.$currentProposedSize.withValue(Size(width: width, height: height)) {
                    graph.update(from: view)
                    Layout.measureAndPlace(graph: graph.root!, in: rect)
                    GraphRenderer.adjustScrollForFocus(root: graph.root, focusedID: focus,
                                                       viewportWidth: width, viewportHeight: height)
                    GraphRenderer.adjustScrollForExplicitTarget(root: graph.root,
                                                                viewportWidth: width, viewportHeight: height)
                    GraphRenderer.render(graph.root!, into: &buffer, context: RenderContext(rect: rect))
                }
            }
        }
        GraphRenderer.reportScrollTargetVisibility(root: graph.root)
        engine.rebuildIndex(root: graph.root!)
        return buffer.rowTexts
    }

    var scrollNode: AttributeNode { Self.scrollNode(in: graph.root!)! }

    private static func scrollNode(in node: AttributeNode) -> AttributeNode? {
        if case .layout(let info) = node.kind, case .scroll = info.kind { return node }
        return node.children.lazy.compactMap { scrollNode(in: $0) }.first
    }

    func press(_ key: Key, times: Int = 1) {
        let node = scrollNode
        guard case .layout(let info) = node.kind, case .scroll(let axes) = info.kind else { return }
        for _ in 0..<times {
            _ScrollMath.mutateOffset(event: KeyEvent(key: key), axis: axes, node: node)
        }
    }

    @discardableResult
    func wheel(_ key: Key, steps: Int = 1) -> Bool {
        engine.routeWheel(KeyEvent(key: key), root: graph.root!, x: 1, y: 1, policy: .hoverFollows, steps: steps)
    }

    /// The node an `.id(id)` tags.
    func tagged(_ id: AnyHashable) -> NodeID? {
        func find(_ node: AttributeNode) -> NodeID? {
            if case .modifier(.explicitID(let tag)) = node.kind, tag == id { return node.id }
            return node.children.lazy.compactMap(find).first
        }
        return find(graph.root!)
    }
}

@Suite("A scroll view scrolls both ways")
@MainActor
struct ScrollBothWaysTests {

    // MARK: - The axis set

    @Test func itTakesSwiftUIsAxisSet() {
        let both = ScrollView([.horizontal, .vertical]) { Text("x") }
        #expect(both.axes == [.horizontal, .vertical])
        let set: Axis.Set = .horizontal
        #expect(ScrollView(set) { Text("x") }.axes == .horizontal)
        #expect(ScrollView { Text("x") }.axes == .vertical)
        #expect(ScrollView { Text("x") }.showsIndicators)
    }

    @Test func aScrollAxisStillNamesTheAxes() {
        let axis: ScrollAxis = .horizontal
        #expect(ScrollView(axis) { Text("x") }.axes == .horizontal)
        #expect(ScrollView(.vertical) { Text("x") }.axes == Axis.Set.vertical)
    }

    // MARK: - Measurement

    /// Laid out at its natural size: no line wraps at the viewport's width,
    /// and the view opens on the top-leading corner.
    @Test func itShowsTheContentsTopLeadingCornerUnwrapped() {
        let screen = Screen(Sheet(showsIndicators: false))
        #expect(screen.draw() == ["A012345678", "B012345678", "C012345678", "D012345678", "E012345678"])
    }

    /// In a stack it takes the space its siblings leave, both ways, rather
    /// than its content's size: the footer stays on the last row.
    @Test func itFillsWhatAStackLeavesIt() {
        let screen = Screen(height: 7, VStack(spacing: 0) {
            Text("title")
            Sheet(showsIndicators: false)
            Text("footer")
        })
        #expect(screen.draw() == ["title", "A012345678", "B012345678", "C012345678",
                                  "D012345678", "E012345678", "footer"])
        let wide = Screen(width: 16, height: 3, HStack(spacing: 0) {
            Text("|")
            Sheet(showsIndicators: false)
            Text("|")
        })
        // Each `|` is one line tall, so only the first row has them; the
        // sheet takes the fourteen columns between.
        #expect(wide.draw() == ["|A0123456789abc|", " B0123456789abc", " C0123456789abc"])
    }

    // MARK: - Scrolling

    /// Three columns across, the line letter and `0`, `1` scroll out of
    /// sight; back across, the letters show which lines are in sight.
    @Test func arrowsMoveEachAxis() {
        let screen = Screen(Sheet(showsIndicators: false))
        screen.draw()
        screen.press(.right, times: 3)
        screen.press(.down, times: 2)
        #expect(screen.draw() == Array(repeating: "23456789ab", count: 5))
        screen.press(.left, times: 3)
        #expect(screen.draw() == ["C012345678", "D012345678", "E012345678", "F012345678", "G012345678"])
        screen.press(.up)
        #expect(screen.draw().first == "B012345678")
    }

    /// Paging and Home/End move the vertical axis, as they do in a vertical
    /// scroll view; each axis stops where its content ends.
    @Test func pagesAndEndsMoveTheVerticalAxisAndEachAxisStopsAtItsEnd() {
        let screen = Screen(Sheet(showsIndicators: false))
        screen.draw()
        screen.press(.pageDown)
        #expect(screen.draw().first == "E012345678", "a page is the viewport less one row")
        screen.press(.end)
        #expect(screen.draw() == ["H012345678", "I012345678", "J012345678", "K012345678", "L012345678"])
        screen.press(.right, times: 50)
        #expect(screen.draw() == Array(repeating: "jklmnopqrs", count: 5),
                "thirty columns in a viewport of ten stop at column 20")
        screen.press(.home)
        #expect(screen.draw().first == "jklmnopqrs", "Home leaves the horizontal offset alone")
        screen.press(.left, times: 50)
        #expect(screen.draw().first == "A012345678")
    }

    @Test func theWheelMovesTheAxisItTurnsOn() {
        let screen = Screen(Sheet(showsIndicators: false))
        screen.draw()
        #expect(screen.wheel(.down, steps: 2))
        #expect(screen.wheel(.right, steps: 4))
        #expect(screen.draw().first == "3456789abc")
        #expect(screen.wheel(.left, steps: 4))
        #expect(!screen.wheel(.left), "at the leading edge the sideways wheel has nothing to move")
        #expect(screen.draw().first == "C012345678")
    }

    // MARK: - Indicators

    /// Both bars show, each in a row or column of its own, so the content's
    /// last line and column can still be scrolled into sight; the corner
    /// where they meet is blank.
    @Test func bothBarsShowWhenBothAxesOverflow() {
        let screen = Screen(Sheet())
        let rows = screen.draw()
        #expect(rows[0] == "A01234567┃")
        #expect(rows[3] == "D01234567▼")
        #expect(rows[4].hasPrefix("━"))
        #expect(rows[4].hasSuffix("▶"))
        #expect(rows[4].count == 9, "the corner under the vertical bar is blank: \(rows[4])")

        screen.press(.end)
        screen.press(.right, times: 50)
        let end = screen.draw()
        #expect(end[0] == "klmnopqrs▲", "columns k…s of the last four lines fill the 9 × 4 the bars leave: \(end)")
        #expect(end[3] == "klmnopqrs┃")
        #expect(end[4].hasPrefix("◀"))
    }

    /// Each bar takes presses for its own axis: the ends step, the track
    /// between them jumps.
    @Test func eachBarScrollsItsOwnAxis() {
        let screen = Screen(Sheet())
        screen.draw()
        // The horizontal bar is row 4, columns 0…8; ▶ is its last cell.
        screen.engine.handleMouseClick(x: 8, y: 4, root: screen.graph.root!)
        #expect(screen.scrollNode.scrollOffsets == PerAxis(horizontal: 1, vertical: 0))
        // The vertical bar is column 9, rows 0…3; ▼ is its last cell.
        screen.engine.handleMouseClick(x: 9, y: 3, root: screen.graph.root!)
        #expect(screen.scrollNode.scrollOffsets == PerAxis(horizontal: 1, vertical: 1))
        #expect(screen.draw()[0] == "012345678▲", "line B from its first digit")
        // The track's last cell before ▶ is as far across as it goes:
        // thirty columns in nine.
        screen.engine.handleMouseClick(x: 7, y: 4, root: screen.graph.root!)
        #expect(screen.scrollNode.scrollOffsets.horizontal == 21)
    }

    @Test func onlyTheOverflowingAxisGetsABar() {
        let short = Screen(height: 14, Sheet())
        let rows = short.draw()
        #expect(rows[0] == "A012345678", "no vertical bar for content that fits its height")
        #expect(rows[13].hasSuffix("▶"))
    }

    @Test func showsIndicatorsFalseHidesThem() {
        let screen = Screen(Sheet(showsIndicators: false))
        #expect(screen.draw()[4] == "E012345678")
    }

    @Test func theModifierHidesThemToo() {
        let screen = Screen(Sheet().scrollIndicators(.hidden))
        #expect(screen.draw()[4] == "E012345678")
    }

    /// The parameter is the view's own word, nearer to it than any modifier:
    /// `.scrollIndicators(.visible)` around it does not bring them back.
    @Test func aViewThatSaysNoKeepsThemHiddenUnderAVisibleModifier() {
        let screen = Screen(Sheet(showsIndicators: false).scrollIndicators(.visible))
        #expect(screen.draw()[4] == "E012345678")
    }

    @Test func aVerticalScrollViewHidesItsBarThroughTheParameter() {
        let screen = Screen(height: 3, ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 0) { ForEachWithID(lines, id: \.self) { Text($0) } }
        })
        // A vertical scroll view wraps at its width: line A takes three
        // rows of ten, and none of the ten columns goes to a bar.
        #expect(screen.draw() == ["A012345678", "9abcdefghi", "jklmnopqrs"],
                "content keeps the column a bar would take")
    }

    // MARK: - Position, anchor, visibility and focus

    @Test func aDefaultAnchorPlacesBothAxes() {
        let screen = Screen(Sheet(showsIndicators: false).defaultScrollAnchor(.bottomTrailing))
        #expect(screen.draw() == Array(repeating: "jklmnopqrs", count: 5))
        #expect(screen.scrollNode.scrollOffsets == PerAxis(horizontal: 20, vertical: 7),
                "lines H…L, the last five of twelve")
    }

    @Test func aBoundPositionBringsAViewIntoSightBothWays() {
        var position: Int? = 1507
        let binding = Binding(get: { position }, set: { position = $0 })
        let screen = Screen(width: 20, height: 5, Grid().scrollPosition(id: binding))
        let rows = screen.draw()
        #expect(rows[4].hasSuffix("r15c7"), "the least movement shows it at the bottom trailing edge: \(rows)")

        position = 302
        let anchored = Screen(width: 20, height: 5, Grid().scrollPosition(id: binding, anchor: .topLeading))
        #expect(anchored.draw()[0].hasPrefix("r03c2"))
    }

    @Test func scrollingReportsTheViewAtTheTopLeadingCorner() {
        var position: Int?
        let binding = Binding(get: { position }, set: { position = $0 })
        let screen = Screen(width: 20, height: 5, Grid().scrollPosition(id: binding))
        screen.draw()
        screen.wheel(.down, steps: 2)
        screen.wheel(.right, steps: 6)
        screen.draw()
        #expect(position == 201)
    }

    @Test func visibilityCountsTheShareShownOnBothAxes() {
        final class Seen { var last: [Int] = [] }
        let seen = Seen()
        let screen = Screen(width: 20, height: 5, Grid().onScrollTargetVisibilityChange(idType: Int.self) {
            seen.last = $0
        })
        screen.draw()
        // Columns 0…2 show whole; column 3 shows two of its five cells.
        #expect(seen.last == (0..<5).flatMap { row in (0..<3).map { row * 100 + $0 } })
    }

    @Test func focusIsScrolledIntoSightBothWays() {
        let screen = Screen(width: 20, height: 5, Grid())
        screen.draw()
        let rows = screen.draw(focus: screen.tagged(1809))
        #expect(rows[4].hasSuffix("r18c9"), "\(rows)")
    }
}
