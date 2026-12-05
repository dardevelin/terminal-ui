/// One value for each axis — a scroll view's offsets, extents and bars.
struct PerAxis<Value> {
    var horizontal: Value
    var vertical: Value

    init(horizontal: Value, vertical: Value) {
        self.horizontal = horizontal
        self.vertical = vertical
    }

    /// The same value on both axes.
    init(_ both: Value) {
        self.init(horizontal: both, vertical: both)
    }

    subscript(axis: Axis) -> Value {
        get { axis == .horizontal ? horizontal : vertical }
        set {
            if axis == .horizontal { horizontal = newValue } else { vertical = newValue }
        }
    }
}

extension PerAxis: Equatable where Value: Equatable {}

extension Axis.Set {
    /// The axes in the set, horizontal first.
    var members: [Axis] {
        Axis.allCases.filter { contains(Axis.Set($0)) }
    }

    /// The set as the developer tools print it: `H`, `V` or `HV`.
    var letters: String {
        members.map { $0 == .horizontal ? "H" : "V" }.joined()
    }
}

/// How a scroll view lays its content out in a viewport: the width the
/// content is laid out at, and what is left of the viewport once the
/// scrollbars have taken their row or column.
struct ScrollLayout: Equatable {
    /// The scroll view's rect size this was worked out for.
    let viewport: Size
    /// The width the content is laid out at: the viewport's, less a
    /// vertical bar's column; the content's natural width when it scrolls
    /// across, or at least the visible width when it scrolls both ways. A
    /// horizontal scroll view lays out at its natural width, the
    /// measurer's 0.
    let width: Int
    /// The cells the content shows through.
    let visible: Size
}

/// A scroll view's content as the next frame will draw it, for the passes
/// that place the scroll offset before render: where a view inside starts,
/// how far the content runs, which tagged view sits at a point.
///
/// Render stacks the content at the width it is drawn at — the viewport,
/// one column narrower when the scrollbar takes the last one — with each
/// stack's spacing between children and each modifier's inset before its
/// child. Positions are worked out the same way. Measured at no width, as
/// if nothing wrapped, and stacked with no spacing or insets, a chat
/// transcript's entries were all misplaced: bringing one into sight scrolled
/// when it was already in sight, and to the wrong place when it was not.
struct ScrollContent {
    /// The scroll view's content child.
    let root: AttributeNode
    /// The axes the scroll view scrolls along.
    let axes: Axis.Set
    /// The cells the content shows through.
    let visible: Size
    /// The width the content is laid out at; 0 for its natural width.
    let width: Int
    /// What the content is measured under — the scroll view's own
    /// environment, which render will draw it in.
    let environment: EnvironmentValues

    /// The content of `scroll`, nil when it is not a scroll view with
    /// content. Before the first render the scroll view has no rect, and
    /// `fallback`, the terminal, stands in for its viewport.
    init?(of scroll: AttributeNode, environment: EnvironmentValues, fallback: Size) {
        guard case .layout(let info) = scroll.kind, case .scroll(let axes) = info.kind,
              let content = scroll.children.first else { return nil }
        root = content
        self.axes = axes
        self.environment = environment
        let viewport = Size(width: scroll.rect.width > 0 ? scroll.rect.width : fallback.width,
                            height: scroll.rect.height > 0 ? scroll.rect.height : fallback.height)
        // The layout render chose last frame, while the viewport is the one
        // it chose it for: worked out again, it is one more measure of the
        // whole content, at a width that evicts the measure render keeps.
        let layout = scroll.scrollLayout.flatMap { $0.viewport == viewport ? $0 : nil }
            ?? GraphContext.$currentEnvironment.withValue(environment) {
                GraphRenderer.scrollLayout(of: content, axes: axes, viewport: viewport,
                                           showIndicators: GraphRenderer.showsIndicators(scroll, in: environment))
            }
        width = layout.width
        visible = layout.visible
    }

    /// The axes the offset moves along.
    var scrolledAxes: [Axis] { axes.members }

    /// How much of the content shows along `axis`.
    func viewportSize(_ axis: Axis) -> Int {
        axis == .horizontal ? visible.width : visible.height
    }

    /// How far the content runs along `axis`.
    func total(_ axis: Axis) -> Int {
        measured { extent(of: root, along: axis, width: width) }
    }

    /// Where the view `id` starts along each scrolled axis, and its size
    /// there; an axis the view does not scroll along reads 0.
    func position(of id: NodeID) -> PerAxis<(start: Int, size: Int)>? {
        measured {
            var found: PerAxis<(start: Int, size: Int)>?
            walk(root, at: PerAxis(0), width: width, known: PerAxis(nil)) { node, start, size in
                guard node.id == id else { return false }
                var placed = PerAxis((start: 0, size: 0))
                for axis in scrolledAxes { placed[axis] = (start[axis], size(axis)) }
                found = placed
                return true
            }
            return found
        }
    }

    /// Every `.id(_:)`-tagged view, in order, with the span it covers along
    /// each scrolled axis; an axis the view does not scroll along reads
    /// `0..<0`.
    func taggedExtents() -> [(id: AnyHashable, spans: PerAxis<Range<Int>>)] {
        measured {
            var extents: [(id: AnyHashable, spans: PerAxis<Range<Int>>)] = []
            walk(root, at: PerAxis(0), width: width, known: PerAxis(nil)) { node, start, size in
                if case .modifier(.explicitID(let id)) = node.kind {
                    var spans = PerAxis(0..<0)
                    for axis in scrolledAxes { spans[axis] = start[axis]..<(start[axis] + size(axis)) }
                    extents.append((id, spans))
                }
                return false
            }
            return extents
        }
    }

    private func scrolls(_ axis: Axis) -> Bool {
        axes.contains(Axis.Set(axis))
    }

    private func measured<T>(_ body: () -> T) -> T {
        GraphContext.$currentEnvironment.withValue(environment, operation: body)
    }

    /// A node's size along `axis` when laid out `width` wide: that width
    /// across, unless the content is laid out at its natural width.
    private func extent(of node: AttributeNode, along axis: Axis, width: Int) -> Int {
        switch axis {
        case .horizontal: width > 0 ? width : GraphMeasurer.measureWidth(node)
        case .vertical: GraphMeasurer.measureHeight(node, proposedWidth: width)
        }
    }

    /// Visit `node` and what lies under it with where each starts along the
    /// scrolled axes and its size there, until `visit` returns true; returns
    /// whether it did. `known` holds the node's extents its stack already
    /// measured, so a row is measured once.
    ///
    /// Mirrors how render stacks a scroll view's content (`renderVStack`,
    /// `renderHStack`): stack placement lives in render, not in `Layout`,
    /// so there is no placed rect to read before render. Once it moves into
    /// `Layout`, this becomes `measureAndPlace` and a read of each node's
    /// rect. A stack across the axis it scrolls along places its children
    /// by its alignment only when the scroll view scrolls that way too.
    @discardableResult
    private func walk(_ node: AttributeNode, at start: PerAxis<Int>, width: Int, known: PerAxis<Int?>,
                      _ visit: (AttributeNode, PerAxis<Int>, (Axis) -> Int) -> Bool) -> Bool {
        if visit(node, start, { known[$0] ?? extent(of: node, along: $0, width: width) }) { return true }
        if node.setsEnvironment {
            var environment = GraphContext.currentEnvironment ?? EnvironmentValues()
            node.applyEnvironment(to: &environment)
            return GraphContext.$currentEnvironment.withValue(environment) {
                walkChildren(of: node, at: start, width: width, visit)
            }
        }
        switch node.kind {
        case .layout(let info) where info.kind == .vstack && scrolls(.vertical):
            var position = start
            for child in GraphRenderer.effectiveChildren(of: node) {
                let height = extent(of: child, along: .vertical, width: width)
                var childWidth = width
                if scrolls(.horizontal) {
                    childWidth = GraphRenderer.vstackChildWidth(child, available: width,
                                                                alignment: info.alignment.horizontal)
                    position.horizontal = start.horizontal
                        + info.alignment.horizontal.offset(for: childWidth, in: width)
                }
                let childKnown = PerAxis(horizontal: scrolls(.horizontal) ? childWidth : nil, vertical: height)
                if walk(child, at: position, width: childWidth, known: childKnown, visit) { return true }
                position.vertical += height + info.spacing
            }
            return false
        case .layout(let info) where info.kind == .hstack && scrolls(.horizontal):
            let children = GraphRenderer.effectiveChildren(of: node)
            // Laid out at a width, as render lays out a stack scrolled both
            // ways; at its natural width, each child is its own.
            let widths = width > 0
                ? GraphRenderer.hstackChildWidths(children, info: info, availableWidth: width)
                : children.map(GraphMeasurer.measureWidth)
            let height = scrolls(.vertical) ? known.vertical ?? extent(of: node, along: .vertical, width: width) : 0
            var position = start
            for (child, childWidth) in zip(children, widths) {
                var childHeight: Int?
                if scrolls(.vertical) {
                    let placed = GraphRenderer.hstackChildHeight(child, available: height,
                                                                 proposedWidth: max(1, childWidth),
                                                                 alignment: info.alignment.vertical)
                    position.vertical = start.vertical + info.alignment.vertical.offset(for: placed, in: height)
                    childHeight = placed
                }
                let childKnown = PerAxis(horizontal: childWidth, vertical: childHeight)
                if walk(child, at: position, width: width > 0 ? max(1, childWidth) : width,
                        known: childKnown, visit) { return true }
                position.horizontal += childWidth + info.spacing
            }
            return false
        case .modifier(let effect):
            let child = Layout.childRect(for: effect, outerWidth: width)
            var inset = start
            if scrolls(.horizontal) { inset.horizontal += child.x }
            if scrolls(.vertical) { inset.vertical += child.y }
            return walkChildren(of: node, at: inset, width: width > 0 ? max(1, child.width) : width, visit)
        default:
            return walkChildren(of: node, at: start, width: width, visit)
        }
    }

    private func walkChildren(of node: AttributeNode, at start: PerAxis<Int>, width: Int,
                              _ visit: (AttributeNode, PerAxis<Int>, (Axis) -> Int) -> Bool) -> Bool {
        node.children.contains { walk($0, at: start, width: width, known: PerAxis(nil), visit) }
    }
}
