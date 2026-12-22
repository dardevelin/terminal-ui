/// The inherited drawing state a render walk carries into each node: the
/// ambient ``Style`` (modifiers accumulate into it on the way down) and the
/// rect the node may draw within.
public struct RenderContext {
    /// Ambient text style — foreground, background, and attributes inherited
    /// from enclosing modifiers.
    public var style: Style
    /// The cell region this node draws within, in buffer coordinates.
    public var rect: Rect

    /// Creates a context for a render walk — `.plain` style unless the
    /// caller is continuing an inherited chain.
    public init(style: Style = .plain, rect: Rect) {
        self.style = style
        self.rect = rect
    }
}

/// Renderer that walks the attribute graph instead of the view tree.
/// Switches on NodeKind enum — no Any, no as?, no protocol conformance checks.
public enum GraphRenderer {

    /// Render `node`, then draw every presentation in it over the full
    /// buffer.
    ///
    /// A modal is a *screen-level* presentation: it dims everything and
    /// centres on the terminal. But `ScrollView` renders its content into a
    /// local buffer that is later blitted (see `renderLayout`'s scroll
    /// cases), so a modal drawn where it is declared would centre on that
    /// sub-buffer and be clipped by the blit — the dialog lands inside the
    /// scrolled pane instead of over the app. Drawing presentations after the
    /// walk detaches them from wherever they happen to be declared, which is
    /// the same reason SwiftUI's sheets don't inherit the declaring view's
    /// geometry. `Presentations` decides the order, so focus and the
    /// pointer agree with what ends up on top.
    public static func render(_ node: AttributeNode, into buffer: inout CellBuffer, context: RenderContext) {
        renderNode(node, into: &buffer, context: context)
        for content in Presentations(in: node).inDrawOrder {
            switch content.parent?.presentationPlacement ?? .centered {
            case .centered: compositePresentation(content, effect: .modal(isPresented: true), into: &buffer)
            case .trailing: compositeInspector(content, into: &buffer)
            case .anchored(let point): compositeMenu(content, at: point, into: &buffer)
            }
        }
    }

    static func renderNode(_ node: AttributeNode, into buffer: inout CellBuffer, context: RenderContext) {
        // An empty rect keeps the pointer out of a row its list does not
        // draw, and out of a hidden view, whose subtree layout emptied.
        if node.isHeldOutOfWindow || node.isHidden {
            node.rect = Rect(x: context.rect.x, y: context.rect.y, width: 0, height: 0)
            return
        }
        #if DEBUG
        // A row taller than its list's window — the one row a list cuts, the
        // held-out row having returned above — is drawn from its top and
        // cut at the window's foot. That clip is the list's choice, not the
        // row's layout bug, so what falls below the cut is excused as under
        // `.overflowOK()`; the second pass finds the flag set and draws.
        if node._rowWindowLines != nil, GraphContext.currentEnvironment?.overflowAllowed != true {
            var excused = GraphContext.currentEnvironment ?? EnvironmentValues()
            excused.overflowAllowed = true
            withUnsafeMutablePointer(to: &buffer) { bufPtr in
                GraphContext.$currentEnvironment.withValue(excused) {
                    renderNode(node, into: &bufPtr.pointee, context: context)
                }
            }
            return
        }
        #endif
        // Record resolved rect on every node — used for hit testing
        node.rect = context.rect

        // Snapshot the in-flight environment onto the node so handlers
        // and tooling can read per-subtree resolved env between events
        // without replaying the render walk. SwiftUI's @Environment
        // reads target the same kind of cache. The snapshot is captured
        // BEFORE descending into children — the parent env is what this
        // node sees, descendants update their own slot when the
        // .environment modifier path mutates the in-flight context.
        let environment = GraphContext.currentEnvironment ?? EnvironmentValues()
        node._resolvedEnv = environment

        #if DEBUG
        DevTracer.shared.traceLayoutPlace(node.debugName, rect: context.rect)
        #endif

        // Propagate proposed size to this node's subtree so `GeometryReader`
        // reports the actual allocated rect rather than the root terminal
        // size. Without this, a `GeometryReader` inside a narrow nested
        // layout would still think it had the whole screen to work with —
        // the bug that left `TextInput` over-budgeting its horizontal
        // scroll window in the Storybook preview pane.
        let proposed = Size(width: context.rect.width, height: context.rect.height)
        // The `withUnsafeMutablePointer` dance lets the `inout buffer`
        // parameter cross the @TaskLocal closure boundary — Swift
        // closures can't capture `inout` directly, but a pointer-by-
        // value closure can dereference back into the original storage.
        withUnsafeMutablePointer(to: &buffer) { bufPtr in
            GraphContext.$currentProposedSize.withValue(proposed) {
                // Rect-clip enforcement + overflow detection. Every node's
                // writes are bounded to its assigned rect intersected with
                // all ancestors' rects, so a misbehaving child can't punch
                // through a parent's border/frame. `withClipMeasured` also
                // returns the count of writes the clip dropped anywhere in
                // this subtree — when non-zero, a node outside every
                // `.overflowOK()` emits a `componentOverflow` framework
                // warning so the layout bug is loud instead of silent, and
                // a node inside one takes the count back, so no view around
                // it reports what the marked subtree was excused.
                let droppedCells = bufPtr.pointee.withClipMeasured(context.rect) { buffer in
                    switch node.kind {
                    case .primitive(let content):
                        if let canvas = node.canvas {
                            renderCanvas(canvas, node: node, into: &buffer, context: context)
                        } else {
                            renderPrimitive(content, of: node, into: &buffer, context: context)
                        }

                    case .layout(let info):
                        renderLayout(node, info: info, into: &buffer, context: context)

                    case .modifier(let effect):
                        renderModifier(node, effect: effect, into: &buffer, context: context)

                    case .viewBody(let info):
                        #if DEBUG
                        DevTracer.shared.traceBodyEvaluated(info.viewTypeName)
                        #endif
                        // Phase separation: GeometryReader rebuilders run in
                        // the layout phase (`Layout.measureAndPlace`) before
                        // render reaches them. The runtime always calls
                        // measureAndPlace ahead of render so the GR's child
                        // subtree is already at the right size when render
                        // arrives — this branch is a pure draw on the
                        // production path.
                        //
                        // Defensive fallback for direct-render callers (unit
                        // tests that drive `GraphRenderer.render` without a
                        // prior `Layout.measureAndPlace`): if the GR's
                        // last-laid-out size doesn't match the current rect,
                        // fire the rebuilder once and stamp the size. This
                        // keeps existing test fixtures working while the
                        // runtime contract stays "render is pure."
                        if let rebuild = node.geometryRebuilder {
                            let size = Size(width: context.rect.width, height: context.rect.height)
                            if node._lastLaidOutSize != size {
                                rebuild(size, node)
                                node._lastLaidOutSize = size
                            }
                        } else if let rebuild = node.rowWindowRebuilder,
                                  node._lastLaidOutSize?.width != context.rect.width {
                            rebuild(context.rect.width)
                            node._lastLaidOutSize = Size(width: context.rect.width, height: context.rect.height)
                        }
                        for child in node.children {
                            renderNode(child, into: &buffer, context: context)
                        }
                        // A view is where its body is drawn, as a modifier
                        // that draws nothing of its own is (see
                        // `ModifierEffect.isWhereItsContentIs`). A reader
                        // is a container its parent sizes, and keeps its rect.
                        if node.geometryRebuilder == nil, node.rowWindowRebuilder == nil,
                           node.children.count == 1 {
                            node.rect = node.children[0].rect
                        }
                    }
                }
                #if DEBUG
                if droppedCells > 0 {
                    // Read from the snapshot taken above, not the node's
                    // slot: a node marked dirty while its body drew has had
                    // that slot cleared.
                    if environment.overflowAllowed {
                        // Every enclosing node measures the counter across
                        // its own subtree, so rewinding it to this scope's
                        // starting count hides the excused cells from all of
                        // them, not only from this node.
                        bufPtr.pointee.clipRejectedWrites -= droppedCells
                    } else {
                        DebugStream.shared.emitWarning(
                            .componentOverflow,
                            message: "node \(node.debugName) wrote \(droppedCells) cell(s) outside its assigned rect (\(context.rect.width)×\(context.rect.height) at (\(context.rect.x), \(context.rect.y))). Layout bug? Suppress with `.overflowOK()` if intentional."
                        )
                    }
                }
                #endif
            }
        }
    }

    // MARK: - Primitives (enum switch = jump table)

    /// Blank `columns` of row `y` in `style` — the cells a row of text owns
    /// beside its glyphs.
    private static func blank(_ columns: Range<Int>, row y: Int, style: Style, in buffer: inout CellBuffer) {
        guard !columns.isEmpty else { return }
        let blank = Cell(character: " ", style: style)
        for x in columns { buffer[x, y] = blank }
    }

    static func renderPrimitive(_ content: PrimitiveContent, of node: AttributeNode, into buffer: inout CellBuffer, context: RenderContext) {
        switch content {
        case .text(let spans):
            // Rows come from `TextRows`, as the measurer's height does, so
            // the two cannot disagree on where a line breaks or is cut.
            // Truncation works on the run list rather than a joined string,
            // so each surviving run keeps its own colour.
            //
            // Every cell of every row the text takes — reserved rows too — is
            // drawn in the inherited style where no glyph is, so a
            // `.background` fills the frame rather than stopping where the
            // glyphs do, and a line that shrank since the last frame leaves
            // nothing behind. Only the cells beside a row's glyphs are
            // blanked: blanking the whole row first wrote each cell twice.
            let rect = context.rect
            guard rect.width > 0 && rect.height > 0 else { break }
            let options = TextRowOptions(GraphContext.currentEnvironment)
            let lines = node.textRows(spans, width: rect.width, options: options)
            // Rows align to the widest of them, as SwiftUI's do: a single
            // row never moves, whatever width the stack handed the text.
            let blockWidth = options.alignment == .leading
                ? 0 : lines.rows.reduce(0) { max($0, $1.cells) }
            for offset in 0..<min(lines.height, rect.height) {
                let y = rect.y + offset
                guard offset < lines.rows.count else {
                    blank(rect.x..<(rect.x + rect.width), row: y, style: context.style, in: &buffer)
                    continue
                }
                let row = lines.rows[offset]
                let rowWidth = row.cells
                let indent = options.alignment.indent(ofRowWidth: rowWidth, in: blockWidth)
                // A glyph wider than the whole rect is clipped, not drawn, so
                // its cells are blanked like the rest.
                let glyphs = indent + rowWidth <= rect.width
                    ? (rect.x + indent)..<(rect.x + indent + rowWidth) : rect.x..<rect.x
                blank(rect.x..<glyphs.lowerBound, row: y, style: context.style, in: &buffer)
                blank(glyphs.upperBound..<(rect.x + rect.width), row: y, style: context.style, in: &buffer)
                buffer.writeSpans(lines.spans(of: row), x: rect.x + indent, y: y,
                                  maxWidth: rect.width - indent, maxHeight: 1,
                                  baseStyle: context.style, wrap: false)
            }

        case .spacer:
            break

        case .divider:
            let rect = context.rect
            let orientation = GraphContext.currentEnvironment?.dividerOrientation ?? .horizontal
            let cell = Cell(character: orientation.glyph, style: context.style)
            switch orientation {
            case .horizontal:
                for x in rect.x..<(rect.x + rect.width) { buffer[x, rect.y] = cell }
            case .vertical:
                for y in rect.y..<(rect.y + rect.height) { buffer[rect.x, y] = cell }
            }

        case .progressBar(let value, let label, let filled, let empty):
            let width = context.rect.width
            let labelPart = label.map { $0 + " " } ?? ""
            let percentText = " \(Int(value * 100))%"
            let barWidth = max(0, width - labelPart.displayWidth - percentText.count)
            let filledCount = Int(Double(barWidth) * value)
            let emptyCount = barWidth - filledCount
            let barText = labelPart
                + String(repeating: filled, count: filledCount)
                + String(repeating: empty, count: emptyCount)
                + percentText
            buffer.write(barText, x: context.rect.x, y: context.rect.y, style: context.style)

        case .spinner(let frame, let style):
            let text = style.glyph(at: frame)
            buffer.write(text, x: context.rect.x, y: context.rect.y, style: context.style)

        case .empty:
            break

        case .cellBuffer(let source):
            // Blit source[x, y] → buffer[rect.x + x, rect.y + y] for
            // the intersection of source dimensions and rect.
            // Source .empty cells DO write through — the user's
            // buffer is authoritative content; blanks are real.
            // (ScrollView's local-buffer blit skips .empty for a
            // different reason — it's masking out unpainted regions.)
            let cols = min(source.width, context.rect.width)
            let rows = min(source.height, context.rect.height)
            for y in 0..<rows {
                for x in 0..<cols {
                    buffer[context.rect.x + x, context.rect.y + y] = source[x, y]
                }
            }
        }
    }

    // MARK: - Layout

    static func renderLayout(_ node: AttributeNode, info: LayoutInfo, into buffer: inout CellBuffer, context: RenderContext) {
        // Flatten structural children (ForEach/TupleView layout nodes) so their
        // children participate directly in the parent's layout axis.
        // Graph identity nodes are preserved — only the renderer sees through them.
        let children = effectiveChildren(of: node)
        guard !children.isEmpty else { return }

        // Clear-before-layout to prevent shrunk-content bleed.
        // A VStack whose rows can change length (e.g. List swapping "epsilone"
        // for "epsilon") must blank its rect before re-laying children so
        // the vacated trailing cells aren't left with stale glyphs. ZStack
        // is SKIPPED because its semantics are stacking — each child draws on
        // top of the previous, blanking would wipe the layers below. Scroll
        // is SKIPPED because it composites via a local buffer, already
        // producing a clean viewport.
        switch info.kind {
        case .vstack, .hstack:
            buffer.fill(context.rect, character: " ", style: context.style)
        case .zstack, .scroll:
            break
        case .split:
            // Split owns its rect arithmetic in Layout (Layer 2) and
            // each child's rect carries its slice. Clear the parent
            // rect once so divider columns/rows aren't ghosted from
            // the previous frame, then walk children + draw dividers.
            buffer.fill(context.rect, character: " ", style: context.style)
        }

        switch info.kind {
        case .vstack:
            withDividers(.horizontal, in: &buffer) {
                renderVStack(children, info: info, into: &$0, context: context)
            }
        case .hstack:
            withDividers(.vertical, in: &buffer) {
                renderHStack(children, info: info, into: &$0, context: context)
            }
        case .zstack:
            withDividers(.horizontal, in: &buffer) {
                renderZStack(children, into: &$0, context: context)
            }
        case .scroll(let axes):
            renderScroll(node, axes: axes, children: children, into: &buffer, context: context)
        case .split(let axis):
            renderSplit(node, axis: axis, children: children, into: &buffer, context: context)
        }
    }

    /// Run `body`, which draws a stack's children, with every `Divider` under
    /// them ruled `orientation` until a nearer stack says otherwise. Free
    /// when the stack around this one already set the same.
    private static func withDividers(_ orientation: DividerOrientation, in buffer: inout CellBuffer,
                                     _ body: (inout CellBuffer) -> Void) {
        let current = GraphContext.currentEnvironment
        guard (current?.dividerOrientation ?? .horizontal) != orientation else { return body(&buffer) }
        var environment = current ?? EnvironmentValues()
        environment.dividerOrientation = orientation
        withUnsafeMutablePointer(to: &buffer) { bufPtr in
            GraphContext.$currentEnvironment.withValue(environment) { body(&bufPtr.pointee) }
        }
    }

    /// Render a SplitView's children at their pre-stamped rects (set by
    /// `Layout.placeSplit`) and draw the divider glyph in the gap between
    /// adjacent siblings.
    ///
    /// Layer-2 contract: rects are read, never recomputed here.
    /// Divider glyph: U+2502 BOX DRAWINGS LIGHT VERTICAL `│` for
    /// horizontal-axis splits (column gap), U+2500 BOX DRAWINGS LIGHT
    /// HORIZONTAL `─` for vertical-axis splits (row gap).
    private static func renderSplit(
        _ node: AttributeNode,
        axis: SplitAxis,
        children: [AttributeNode],
        into buffer: inout CellBuffer,
        context: RenderContext
    ) {
        for child in children {
            renderNode(child, into: &buffer, context: RenderContext(style: context.style, rect: child.rect))
        }

        // Dividers sit in the 1-cell gap between adjacent child rects.
        let glyph: Character = axis == .horizontal ? "│" : "─"
        let panes = Layout.splitPanes(of: node, axis: axis, in: context.rect)
        for divider in Layout.splitDividers(of: panes, axis: axis) {
            switch axis {
            case .horizontal:
                for y in context.rect.y..<(context.rect.y + context.rect.height) {
                    buffer[divider, y] = Cell(character: glyph, style: context.style)
                }
            case .vertical:
                for x in context.rect.x..<(context.rect.x + context.rect.width) {
                    buffer[x, divider] = Cell(character: glyph, style: context.style)
                }
            }
        }
    }

    /// Collect effective children by flattening nested layout nodes that are
    /// structural (ForEach, TupleView) rather than explicit (VStack, HStack, ZStack).
    /// A structural layout node is one whose viewTypeName in the graph came from
    /// ForEach/TupleView — these should be transparent to the parent's layout axis.
    static func effectiveChildren(of node: AttributeNode) -> [AttributeNode] {
        var result: [AttributeNode] = []
        for child in node.children {
            if isStructuralLayout(child) {
                result.append(contentsOf: effectiveChildren(of: child))
            } else {
                result.append(child)
            }
        }
        return result
    }

    /// A layout node is "structural" if it was synthesised by ForEach or the
    /// `@TerminalViewBuilder` TupleView machinery. User-written
    /// `VStack`/`HStack`/`ZStack` are NOT structural.
    ///
    /// Previously this used a heuristic based on parent-node kind, which mis-
    /// classified user-written VStacks nested inside composite-view bodies as
    /// structural — that broke Button-page arrow navigation, because the outer
    /// VStack holding the sibling Buttons was treated as transparent and the
    /// focus walk stepped past it. Now we read the explicit `isStructural`
    /// flag set at graph construction, so the distinction is reliable.
    static func isStructuralLayout(_ node: AttributeNode) -> Bool {
        if case .layout(let info) = node.kind, info.isStructural { return true }
        return false
    }

    /// Compute spacer distribution: base size per spacer + how many get one extra unit.
    private static func spacerDistribution(spacerCount: Int, available: Int) -> (base: Int, remainder: Int) {
        guard spacerCount > 0 else { return (0, 0) }
        return (available / spacerCount, available % spacerCount)
    }

    /// Consume one spacer unit from a distribution, returning the size for this spacer.
    private static func consumeSpacer(base: Int, remainder: inout Int) -> Int {
        let extra = remainder > 0 ? 1 : 0
        remainder -= extra
        return base + extra
    }

    /// Distribute `available` cells across flex children proportional
    /// to their `grow` weights, mirroring CSS flexbox `flex-grow`.
    /// Returns the per-child cell count in input order. The leftover
    /// remainder (`available % totalWeight`) is dealt out one cell at
    /// a time to the children with the highest fractional share so
    /// the total still sums to `available`.
    ///
    /// Equal-weight inputs collapse to the same equal-split that
    /// `spacerDistribution` produced, so spacers and scroll views
    /// route through this function unchanged.
    private static func weightedDistribution(weights: [Int], available: Int) -> [Int] {
        guard !weights.isEmpty, available > 0 else {
            return Array(repeating: 0, count: weights.count)
        }
        let totalWeight = weights.reduce(0, +)
        guard totalWeight > 0 else {
            return Array(repeating: 0, count: weights.count)
        }
        // Integer floor allocation per child.
        var sizes = weights.map { ($0 * available) / totalWeight }
        var leftover = available - sizes.reduce(0, +)
        // Hand out leftover cells to children with the largest
        // fractional shortfall — compute shortfall = (weight*available)
        // % totalWeight; the higher this is, the closer the child was
        // to rounding up. Largest shortfall first keeps distribution
        // stable and weight-proportional.
        let shortfalls: [(idx: Int, short: Int)] = weights.enumerated().map { (idx, w) in
            (idx, (w * available) % totalWeight)
        }
        let order = shortfalls.sorted { $0.short > $1.short }.map { $0.idx }
        var orderIdx = 0
        while leftover > 0 {
            sizes[order[orderIdx % order.count]] += 1
            leftover -= 1
            orderIdx += 1
        }
        return sizes
    }

    /// `weightedDistribution` with a floor under each child, `minimums` in
    /// the same order as `weights`.
    ///
    /// A child whose share falls short of its floor takes the floor, and the
    /// rest share what that leaves, until every share clears its floor. So
    /// spacers come out equal when there is room and none below its
    /// `minLength` when there is not, as SwiftUI's do. Taking the floor
    /// first and sharing the rest on top would make a spacer with a minimum
    /// wider than its siblings however much room there was.
    ///
    /// The floors are kept even when they add up to more than `available`;
    /// the stack then runs past its rect, and what follows is clipped.
    private static func flexDistribution(weights: [Int], minimums: [Int], available: Int) -> [Int] {
        var sizes = Array(repeating: 0, count: weights.count)
        var open = Array(weights.indices)
        var remaining = available
        while true {
            let shares = weightedDistribution(weights: open.map { weights[$0] },
                                              available: remaining)
            let short = open.indices.filter { shares[$0] < minimums[open[$0]] }
            guard !short.isEmpty else {
                for (slot, index) in open.enumerated() { sizes[index] = shares[slot] }
                return sizes
            }
            for slot in short {
                sizes[open[slot]] = minimums[open[slot]]
                remaining -= minimums[open[slot]]
            }
            open = open.indices.filter { !short.contains($0) }.map { open[$0] }
        }
    }

    /// The fewest cells `node` takes along its stack's axis: a
    /// `Spacer(minLength:)`'s minimum, seen through what imposes no size on
    /// it, and 0 for anything else.
    static func flexMinimum(of node: AttributeNode) -> Int {
        if case .primitive(.spacer) = node.kind { return max(0, node.spacerMinLength ?? 0) }
        return flexBearingChild(of: node).map(flexMinimum) ?? 0
    }

    /// Row height a `VStack` `availableHeight` tall and `width` wide
    /// allocates to each child, in child order: the vertical twin of
    /// `hstackChildWidths`.
    private static func vstackChildHeights(_ children: [AttributeNode], info: LayoutInfo,
                                           availableHeight: Int, width: Int) -> [Int] {
        let gaps = info.spacing * max(0, children.count - 1)
        if prioritiesDiffer(children) {
            return prioritizedLengths(children, available: max(0, availableHeight - gaps),
                                      horizontal: false,
                                      measure: { measureHeight($0, proposedWidth: width) })
        }
        var flexIndices: [Int] = []
        var flexWeights: [Int] = []
        for (i, child) in children.enumerated() {
            if isVFlexChild(child) {
                flexIndices.append(i)
                flexWeights.append(vFlexGrow(child))
            }
        }

        var childHeights: [Int] = []
        var totalContentHeight = 0
        for child in children {
            if isVFlexChild(child) {
                childHeights.append(0)
            } else {
                let h = measureHeight(child, proposedWidth: width)
                childHeights.append(h)
                totalContentHeight += h
            }
        }

        // Gaps are spent before the flexible children divide what is left,
        // or a spacer would swallow the space the author asked to keep empty.
        let remaining = max(0, availableHeight - totalContentHeight - gaps)
        let perFlex = flexDistribution(weights: flexWeights,
                                       minimums: flexIndices.map { flexMinimum(of: children[$0]) },
                                       available: remaining)
        for (slot, idx) in flexIndices.enumerated() {
            childHeights[idx] = perFlex[slot]
        }
        return childHeights
    }

    static func renderVStack(_ children: [AttributeNode], info: LayoutInfo,
                             into buffer: inout CellBuffer, context: RenderContext) {
        let spacing = info.spacing
        let childHeights = vstackChildHeights(children, info: info,
                                              availableHeight: context.rect.height,
                                              width: context.rect.width)

        var y = context.rect.y
        for (i, child) in children.enumerated() {
            if isVFlexChild(child) {
                let flexHeight = childHeights[i]
                if case .primitive(.spacer) = child.kind {
                    // Drawn as nothing, but placed all the same: the layout
                    // pass left it the whole stack, and hit testing, which
                    // searches the last child first, gave a trailing spacer
                    // every point in it.
                    child.rect = Rect(x: context.rect.x, y: y, width: context.rect.width, height: flexHeight)
                    y += flexHeight
                } else {
                    let width = vstackChildWidth(child, available: context.rect.width,
                                                 alignment: info.alignment.horizontal)
                    let childRect = Rect(
                        x: context.rect.x + info.alignment.horizontal.offset(for: width, in: context.rect.width),
                        y: y, width: width, height: max(1, flexHeight))
                    // Re-stamp the subtree's Layer-2 rects from this
                    // child's anchor. VStack/HStack/Scroll still own
                    // distribution (Layer 3), so the top-level Layout
                    // pass placed this child at the parent's rect; we
                    // need a fresh stamp now that flex resolved the
                    // real slot. Once Layer 3 lands, this call goes
                    // away and render becomes a pure walk.
                    Layout.measureAndPlace(graph: child, in: childRect)
                    renderNode(child, into: &buffer, context: RenderContext(style: context.style, rect: childRect))
                    y += flexHeight
                }
                if i < children.count - 1 { y += spacing }
                continue
            }
            let h = childHeights[i]
            let width = vstackChildWidth(child, available: context.rect.width,
                                         alignment: info.alignment.horizontal)
            let childRect = Rect(
                x: context.rect.x + info.alignment.horizontal.offset(for: width, in: context.rect.width),
                y: y, width: width, height: max(1, h))
            Layout.measureAndPlace(graph: child, in: childRect)
            renderNode(child, into: &buffer, context: RenderContext(style: context.style, rect: childRect))
            y += h
            if i < children.count - 1 { y += spacing }
        }
    }

    /// How wide a child sits across a `VStack`.
    ///
    /// A child that declared a width gets it. One that declared nothing fills
    /// the stack under the default alignment — `Divider` and every
    /// background-filling row depend on that — but asking for `.center` or
    /// `.trailing` is asking for the child to be *placed*, which is only
    /// meaningful once its own width is known, so that case measures.
    static func vstackChildWidth(_ child: AttributeNode, available: Int,
                                 alignment: HorizontalAlignment) -> Int {
        if let declared = declaredWidth(of: child) { return max(1, min(available, declared)) }
        if fillsHorizontally(child) { return available }
        guard alignment != .leading else { return available }
        return max(1, min(available, measureWidth(child)))
    }

    /// Whether a child fills the width it is given whatever the stack's
    /// alignment says.
    ///
    /// Measuring a child is how alignment places it, but some children have a
    /// nominal measurement and draw across everything they are handed. A
    /// `Divider` measures one cell and rules its whole rect, so honouring that
    /// measurement under `.center` turned the rule into a single dash floating
    /// mid-stack; `.frame(maxWidth: .infinity)` is a request for all of it and
    /// cannot mean "centre me at my natural size".
    private static func fillsHorizontally(_ node: AttributeNode) -> Bool {
        isDivider(node) || isFlexChild(node)
    }

    /// Whether `node` is a `Divider`, seen through what imposes no size on
    /// it — a colour, padding, a condition, a view whose `body` it is. The
    /// stack it sits in hands it the stack's whole cross axis, which is the
    /// length of its rule: a styled divider measured to one cell and drew a
    /// dash.
    private static func isDivider(_ node: AttributeNode) -> Bool {
        if case .primitive(.divider) = node.kind { return true }
        return flexBearingChild(of: node).map(isDivider) ?? false
    }

    /// The vertical twin of `fillsHorizontally`.
    private static func fillsVertically(_ node: AttributeNode) -> Bool {
        isVFlexChild(node)
    }

    /// Whether `node`, offered a size, claims all of it along one axis — the
    /// question SwiftUI asks a ZStack's child, which is offered the stack's
    /// size and sits at what it answers.
    ///
    /// A view that fills a stack's axis claims it here too. A scroll view
    /// claims both: it wants all of its content and accepts whatever it is
    /// given. A stack claims what one of its children claims, except that a
    /// Spacer stretches only along its own stack's axis, as `isFlexChild`
    /// has it — directly in a ZStack, along both. A frame or `.flexible`
    /// that states nothing on this axis leaves the answer to its content.
    static func claimsOffered(_ node: AttributeNode, horizontal: Bool) -> Bool {
        if horizontal ? fillsHorizontally(node) : fillsVertically(node) { return true }
        switch node.kind {
        case .layout(let info):
            let spacerAxis: Bool?
            switch info.kind {
            case .scroll: return true
            case .split: return false
            case .hstack: spacerAxis = horizontal
            case .vstack: spacerAxis = !horizontal
            case .zstack: spacerAxis = nil
            }
            return effectiveChildren(of: node).contains { child in
                if case .primitive(.spacer) = child.kind { return spacerAxis ?? true }
                // A rule down a row is as long as the row's other children
                // make it, so it claims neither axis for the row.
                if info.kind == .hstack, isDivider(child) { return false }
                return claimsOffered(child, horizontal: horizontal)
            }
        case .modifier(.frame(let width, let height, let minW, let maxW, let minH, let maxH, _)):
            let statesAxis = horizontal
                ? width != nil || minW != nil || maxW != nil
                : height != nil || minH != nil || maxH != nil
            guard !statesAxis, let child = node.children.first else { return false }
            return claimsOffered(child, horizontal: horizontal)
        case .modifier(.flexible):
            return node.children.first.map { claimsOffered($0, horizontal: horizontal) } ?? false
        case .modifier where fixedAxes(of: node) != nil:
            guard let fixed = fixedAxes(of: node), !(horizontal ? fixed.across : fixed.down),
                  let child = node.children.first else { return false }
            return claimsOffered(child, horizontal: horizontal)
        default:
            return flexBearingChild(of: node).map { claimsOffered($0, horizontal: horizontal) } ?? false
        }
    }

    /// Vertical flex: spacers, vertical scroll views, `.flexible(.vertical)`,
    /// `.frame(maxHeight: .infinity)`, and `GeometryReader` all consume
    /// remaining height. A GeometryReader exists to be told its size — with
    /// no entry here a stack measured it instead, so it collapsed to its
    /// content's natural size, and any view whose body reads its size through
    /// one (`TreeView`) echoed the parent's extent back as a fixed measure
    /// and overflowed the stack. A `WidthReader` is the opposite on this
    /// axis: its content decides its height, so a stack measures it. A stack
    /// holding any of these is one too.
    private static func isVFlexChild(_ node: AttributeNode) -> Bool {
        if node.readerSizing == .proposal || node.canvas != nil { return true }
        if case .primitive(.spacer) = node.kind { return true }
        if case .layout(let info) = node.kind, case .scroll(let axes) = info.kind, axes.contains(.vertical) { return true }
        if case .modifier(.flexible(let axes, _)) = node.kind, axes.contains(.vertical) { return true }
        if case .modifier(.frame(_, let height, _, _, let minH, let maxH, _)) = node.kind {
            if maxH == .infinity { return true }
            // A frame that states nothing down leaves the height to what it
            // holds, as `claimsOffered` has it: `Color.blue.frame(width: 2)`
            // still takes the rows a VStack leaves.
            guard height == nil, minH == nil, maxH == nil else { return false }
            return node.children.first.map(isVFlexChild) ?? false
        }
        if let fixed = fixedAxes(of: node) {
            return !fixed.down && node.children.first.map(isVFlexChild) ?? false
        }
        if let child = flexBearingChild(of: node) { return isVFlexChild(child) }
        // The vertical twin of `isFlexChild`'s rule: a stack holding a view
        // that takes the height it is offered takes it too, as SwiftUI's
        // does. A size-driven List under a heading, in a VStack nested in
        // another, was measured with its stack and given no rows. A Spacer
        // in an HStack stretches only across it, so it does not make the
        // HStack tall.
        if case .layout(let info) = node.kind {
            switch info.kind {
            case .vstack:
                return node.children.contains(where: isVFlexChild)
            case .hstack:
                return node.children.contains { child in
                    if case .primitive(.spacer) = child.kind { return false }
                    return isVFlexChild(child)
                }
            default:
                break
            }
        }
        return false
    }

    /// The width a subtree explicitly asked for, or nil when it asked for
    /// nothing and should take what the stack offers.
    ///
    /// A stack owns its main axis and hands out measured extents there, but it
    /// used to hand every child the *whole* of its cross axis — so
    /// `.frame(width: 8).border()` in a VStack drew its box at the stack's
    /// width and only the text inside reflowed. Insets add themselves on the
    /// way out, because that view occupies ten cells, not eight.
    ///
    /// Only an explicit request shrinks a child. A view that asked for nothing
    /// still fills the cross axis, which is what `Divider` and every
    /// background-filling row rely on.
    static func declaredWidth(of node: AttributeNode) -> Int? {
        declaredExtent(of: node, horizontal: true)
    }

    /// The height twin of `declaredWidth` — an HStack's cross axis.
    static func declaredHeight(of node: AttributeNode) -> Int? {
        declaredExtent(of: node, horizontal: false)
    }

    private static func declaredExtent(of node: AttributeNode, horizontal: Bool) -> Int? {
        guard case .modifier(let effect) = node.kind else { return nil }
        let child = node.children.first
        func inner() -> Int? { child.flatMap { declaredExtent(of: $0, horizontal: horizontal) } }

        switch effect {
        case .frame(let width, let height, _, _, _, _, _):
            if let explicit = horizontal ? width : height { return explicit }
            return inner()
        case .padding(let insets):
            return inner().map { $0 + (horizontal ? insets.horizontal : insets.vertical) }
        case .border(_, _, let edges):
            return inner().map { $0 + (horizontal ? edges.horizontalInset : edges.verticalInset) }
        case .flexible(let axes, _):
            // Asked for the space rather than a size, so it is not fixed on
            // that axis — but may still be fixed on the other one.
            let claimsAxis = horizontal ? axes.contains(.horizontal) : axes.contains(.vertical)
            return claimsAxis ? nil : inner()
        // A presentation carries a second subtree whose size is not the base
        // view's to report.
        case .overlay, .backgroundView, .modal:
            return nil
        default:
            return inner()
        }
    }

    /// The child whose flexibility this node inherits, or nil when the node
    /// decides its own size.
    ///
    /// Flexibility is a property of what a subtree *is*, not of the node that
    /// happens to sit on top of it. Reading it off one node's kind stopped at
    /// the first wrapper: a scroll view behind `.environment(...)` collapsed to
    /// one row, a scroll view behind `.border()` took its full natural height
    /// and painted over its siblings, and a composite view whose `body` is a
    /// scroll view — every `Form` — did the same. Three shapes, one missing
    /// rule.
    ///
    /// A `.frame` with an explicit dimension does decide, which is why it is
    /// absent here and why `.frame(height:)` remains the way to bound a
    /// scroll view against a greedy one.
    private static func flexBearingChild(of node: AttributeNode) -> AttributeNode? {
        switch node.kind {
        // A composite view is its body.
        case .viewBody:
            return node.children.first
        // `.fixedSize` states a size on the axes it fixes; the stack
        // questions ask it about the axes it leaves free.
        case .modifier where fixedAxes(of: node) != nil:
            return nil
        case .modifier(let effect):
            switch effect {
            // Painting, lifecycle, focus and dispatch impose no size at all —
            // nor does moving, hiding or ranking a view, which rides on
            // `.onKeyPress` (see `CarriedEffect`);
            // insets add their own cells around whatever they are given
            // without choosing how much that is.
            case .foreground, .background, .bold, .italic, .underline,
                 .focusable, .focusScope, .prefersDefaultFocus,
                 .onKeyPress, .onAppear, .onChange, .onDisappear,
                 .onClick, .onHover, .onPaste,
                 .actions, .environment, .explicitID,
                 .padding, .border, .task,
                 // The second subtree is sized to the base — an overlay, a
                 // background — or drawn apart from it — a dialog, an
                 // inspector's panel — so the base is what is laid out here.
                 // Treated as fixed, a flexible transcript under an inspector
                 // took its whole natural height and pushed the rows below
                 // it off screen.
                 .overlay, .backgroundView, .modal:
                return node.children.first
            // A frame and `.flexible` state a size on their own behalf.
            // Listed rather than defaulted so a new effect has to answer
            // this question.
            case .frame, .flexible:
                return nil
            }
        default:
            return nil
        }
    }

    /// Grow weight for a vertical flex child. Spacers, scroll views,
    /// and `.frame(maxHeight: .infinity)` all weight at 1; only
    /// `.flexible(grow:)` exposes a non-default weight.
    private static func vFlexGrow(_ node: AttributeNode) -> Int {
        if case .modifier(.flexible(_, let grow)) = node.kind { return grow }
        return 1
    }

    /// Column width an `HStack` allocates to each child, in child order.
    ///
    /// Shared by the render walk and by `GraphMeasurer`'s height pass. The
    /// measurer needs it because a child's height depends on the width it
    /// is *actually* given: asking a wrapping `Text` how tall it is at the
    /// stack's full width under-reports it by a row whenever the text fits
    /// the unspaced width but not the width left after siblings and gaps.
    /// The parent then reserves one row too few and the wrap's last line is
    /// clipped. Keeping one implementation is what stops the two passes
    /// disagreeing again.
    ///
    /// Widths are pre-clamp: callers walking left-to-right still have to
    /// clamp against the space actually remaining, as both do.
    static func hstackChildWidths(_ children: [AttributeNode], info: LayoutInfo,
                                  availableWidth: Int) -> [Int] {
        let gaps = info.spacing * max(0, children.count - 1)
        if prioritiesDiffer(children) {
            return prioritizedLengths(children, available: max(0, availableWidth - gaps),
                                      horizontal: true, measure: measureWidth)
        }
        // Identify flex children + their grow weights. Spacers, scroll
        // views, `.flexible(.horizontal)`, and `.frame(maxWidth: .infinity)`
        // all qualify; only `.flexible(grow:)` carries a non-default weight.
        var flexIndices: [Int] = []
        var flexWeights: [Int] = []
        var childWidths: [Int] = []
        var totalContentWidth = 0
        for (i, child) in children.enumerated() {
            if isFlexChild(child) {
                flexIndices.append(i)
                flexWeights.append(flexGrow(child))
                childWidths.append(0)
            } else {
                let w = measureWidth(child)
                childWidths.append(w)
                totalContentWidth += w
            }
        }

        // See the vertical twin: gaps come out before flex divides the rest.
        let remaining = max(0, availableWidth - totalContentWidth - gaps)
        let perFlex = flexDistribution(weights: flexWeights,
                                       minimums: flexIndices.map { flexMinimum(of: children[$0]) },
                                       available: remaining)
        for (slot, idx) in flexIndices.enumerated() {
            childWidths[idx] = perFlex[slot]
        }
        return childWidths
    }

    // MARK: - Layout priority

    /// The first answer `read` gives for a modifier met on the way down
    /// from `node`, through each modifier's content and into each view's
    /// body: what SwiftUI carries up from the view a modifier was set on to
    /// the stack around it. `fallback` when the walk meets a container — a
    /// stack, a reader — or a leaf first.
    private static func carried<Answer>(from node: AttributeNode, _ fallback: Answer,
                                        _ read: (CarriedEffect) -> Answer?) -> Answer {
        var current = node
        while true {
            switch current.kind {
            case .modifier:
                if let effect = current.carriedEffect, let answer = read(effect) { return answer }
            case .viewBody where current.readerSizing == nil:
                break
            default:
                return fallback
            }
            guard let next = current.children.first else { return fallback }
            current = next
        }
    }

    /// The `.layoutPriority` `node` was given, 0 when none was.
    private static func layoutPriority(of node: AttributeNode) -> Double {
        carried(from: node, 0) { effect in
            if case .priority(let value) = effect { value } else { nil }
        }
    }

    /// Whether some of `children` have a priority the others do not. While
    /// none do, a stack divides its space as it did before priorities.
    private static func prioritiesDiffer(_ children: [AttributeNode]) -> Bool {
        guard let first = children.first.map(layoutPriority(of:)) else { return false }
        return children.dropFirst().contains { layoutPriority(of: $0) != first }
    }

    /// The axes `node` fixes when it is a `.fixedSize`; nil for any other.
    private static func fixedAxes(of node: AttributeNode) -> (across: Bool, down: Bool)? {
        guard case .fixedSize(let across, let down) = node.carriedEffect else { return nil }
        return (across, down)
    }

    /// Whether `.fixedSize` gave `node` its ideal size along an axis.
    private static func isFixed(_ node: AttributeNode, horizontal: Bool) -> Bool {
        carried(from: node, false) { effect in
            if case .fixedSize(let fixedAcross, let fixedDown) = effect {
                horizontal ? fixedAcross : fixedDown
            } else {
                nil
            }
        }
    }

    /// How long each of a stack's `children` is along its axis, from the
    /// `available` cells its gaps left, when they do not all share one
    /// priority.
    ///
    /// The priorities are served highest first. Each is served from what
    /// is left once every lower-priority child's due is kept back — the
    /// length it states, or the ideal length `.fixedSize` fixes it at;
    /// nothing for any other, which can be cut to nothing, as a SwiftUI
    /// `Text` can to its ellipsis. Within a priority, the children that
    /// size themselves take what they `measure`, in order, as far as that
    /// reaches — the rule a stack of one priority already follows when it
    /// runs out — and the flexible ones share what is then left by their
    /// grow weights. What a priority leaves serves the next one down.
    ///
    /// Each length is within what was left, so a stack drawing them from
    /// its leading edge fits them all.
    private static func prioritizedLengths(_ children: [AttributeNode], available: Int,
                                           horizontal: Bool,
                                           measure: (AttributeNode) -> Int) -> [Int] {
        let priorities = children.map(layoutPriority(of:))
        let isFlexible = horizontal ? isFlexChild : isVFlexChild
        let grow = horizontal ? flexGrow : vFlexGrow
        func due(_ child: AttributeNode) -> Int {
            if let stated = declaredExtent(of: child, horizontal: horizontal) { return stated }
            return isFixed(child, horizontal: horizontal) ? measure(child) : 0
        }

        var lengths = Array(repeating: 0, count: children.count)
        var left = available
        for priority in Set(priorities).sorted(by: >) {
            let keptBack = children.indices.reduce(0) { kept, index in
                priorities[index] < priority ? kept + due(children[index]) : kept
            }
            let budget = max(0, left - keptBack)
            var remaining = budget
            var flexible: [Int] = []
            for index in children.indices where priorities[index] == priority {
                if isFlexible(children[index]) {
                    flexible.append(index)
                } else {
                    lengths[index] = min(measure(children[index]), remaining)
                    remaining -= lengths[index]
                }
            }
            let shares = weightedDistribution(weights: flexible.map { grow(children[$0]) },
                                              available: remaining)
            for (index, share) in zip(flexible, shares) {
                lengths[index] = share
                remaining -= share
            }
            left -= budget - remaining
        }
        return lengths
    }

    static func renderHStack(_ children: [AttributeNode], info: LayoutInfo,
                             into buffer: inout CellBuffer, context: RenderContext) {
        let spacing = info.spacing
        let childWidths = hstackChildWidths(children, info: info,
                                            availableWidth: context.rect.width)

        let maxX = context.rect.x + context.rect.width
        var x = context.rect.x
        for (i, child) in children.enumerated() {
            if x >= maxX { break }
            if isFlexChild(child) {
                let flexWidth = childWidths[i]
                // Spacers just consume space; scroll views and other
                // flex-marked children render into the allocated rect.
                if case .primitive(.spacer) = child.kind {
                    // Placed though drawn as nothing, as in `renderVStack`.
                    child.rect = Rect(x: x, y: context.rect.y, width: flexWidth, height: context.rect.height)
                    x += flexWidth
                } else {
                    let height = hstackChildHeight(child, available: context.rect.height,
                                                   proposedWidth: max(1, flexWidth),
                                                   alignment: info.alignment.vertical)
                    let childRect = Rect(
                        x: x,
                        y: context.rect.y + info.alignment.vertical.offset(for: height, in: context.rect.height),
                        width: max(1, flexWidth), height: height)
                    Layout.measureAndPlace(graph: child, in: childRect)
                    renderNode(child, into: &buffer, context: RenderContext(style: context.style, rect: childRect))
                    x += flexWidth
                }
                if i < children.count - 1 { x += spacing }
                continue
            }
            let w = childWidths[i]
            let clampedWidth = min(w, maxX - x)
            let height = hstackChildHeight(child, available: context.rect.height,
                                           proposedWidth: max(1, clampedWidth),
                                           alignment: info.alignment.vertical)
            let childRect = Rect(
                x: x,
                y: context.rect.y + info.alignment.vertical.offset(for: height, in: context.rect.height),
                width: max(1, clampedWidth), height: height)
            Layout.measureAndPlace(graph: child, in: childRect)
            renderNode(child, into: &buffer, context: RenderContext(style: context.style, rect: childRect))
            x += w
            if i < children.count - 1 { x += spacing }
        }
    }

    /// The vertical twin of `vstackChildWidth` — how tall a child sits across
    /// an `HStack`. Height needs the child's own width to measure against,
    /// since wrapping makes it width-dependent.
    static func hstackChildHeight(_ child: AttributeNode, available: Int,
                                  proposedWidth: Int,
                                  alignment: VerticalAlignment) -> Int {
        if let declared = declaredHeight(of: child) { return max(1, min(available, declared)) }
        // Not `fillsVertically`: that also answers a ZStack, where a divider
        // rules across and claims no height.
        if fillsVertically(child) || isDivider(child) { return available }
        guard alignment != .top else { return available }
        return max(1, min(available, measureHeight(child, proposedWidth: proposedWidth)))
    }

    /// Whether `node` takes whatever width it is offered, as a Spacer or a
    /// row holding one does.
    static func takesOfferedWidth(_ node: AttributeNode) -> Bool {
        isFlexChild(node)
    }

    /// Whether `node` takes whatever height it is offered: the vertical
    /// twin of `takesOfferedWidth`.
    static func takesOfferedHeight(_ node: AttributeNode) -> Bool {
        isVFlexChild(node)
    }

    /// A child is "flex" if it should consume remaining space in a stack layout.
    /// Spacers, horizontal scroll views, `.flexible(.horizontal)`,
    /// `.frame(maxWidth: .infinity)`, and `GeometryReader` all qualify in
    /// HStacks — see `isVFlexChild` for why the reader is here.
    private static func isFlexChild(_ node: AttributeNode) -> Bool {
        if node.geometryRebuilder != nil || node.canvas != nil { return true }
        if case .primitive(.spacer) = node.kind { return true }
        if case .layout(let info) = node.kind, case .scroll(let axes) = info.kind, axes.contains(.horizontal) { return true }
        if case .modifier(.flexible(let axes, _)) = node.kind, axes.contains(.horizontal) { return true }
        if case .modifier(.frame(let width, _, let minW, let maxW, _, _, _)) = node.kind {
            if maxW == .infinity { return true }
            // The width twin of `isVFlexChild`'s rule: `Color.gray.frame(height: 1)`
            // takes the columns an HStack leaves.
            guard width == nil, minW == nil, maxW == nil else { return false }
            return node.children.first.map(isFlexChild) ?? false
        }
        // Fixed across, a view takes its ideal width, not what it is offered.
        if let fixed = fixedAxes(of: node) {
            return !fixed.across && node.children.first.map(isFlexChild) ?? false
        }
        if let child = flexBearingChild(of: node) { return isFlexChild(child) }
        // A stack holding a view that takes what it is offered takes it
        // itself, as SwiftUI's does: an HStack with a Spacer, nested in
        // another, stayed at its natural width, and what followed the Spacer
        // never reached the edge. A Spacer in a VStack stretches only down
        // the VStack, so it does not make the VStack wide.
        if case .layout(let info) = node.kind {
            switch info.kind {
            case .hstack:
                return node.children.contains(where: isFlexChild)
            case .vstack:
                return node.children.contains { child in
                    if case .primitive(.spacer) = child.kind { return false }
                    return isFlexChild(child)
                }
            default:
                break
            }
        }
        return false
    }

    /// Grow weight for a horizontal flex child. Spacers, scroll views,
    /// and `.frame(maxWidth: .infinity)` all weight at 1; only
    /// `.flexible(grow:)` exposes a non-default weight.
    private static func flexGrow(_ node: AttributeNode) -> Int {
        if case .modifier(.flexible(_, let grow)) = node.kind { return grow }
        return 1
    }

    // MARK: - Scroll

    /// Render a scroll container: render content into a local buffer at natural size
    /// along its scroll axes, then blit the visible slice (offset by the scroll
    /// offsets) into the main buffer.
    ///
    /// Two-phase approach prevents content bleeding past the viewport boundary
    /// (e.g. into border columns). The local buffer acts as a clip mask.
    ///
    /// After blitting, a small edge-indicator glyph is painted in the last
    /// viewport cell of each direction that has scrollable content remaining
    ///. Indicator visibility is controlled by the `scrollIndicators`
    /// environment value.
    static func renderScroll(_ node: AttributeNode, axes: Axis.Set, children: [AttributeNode],
                             into buffer: inout CellBuffer, context: RenderContext) {
        guard let contentChild = node.children.first else { return }
        let viewport = context.rect
        let environment = scrollEnvironment(of: node)
        let affordance = ScrollAffordance(environment: environment, node: node)
        let showIndicators = affordance.isVisible
        // Claimed below only if a track is actually painted; a pane whose
        // content fits must not swallow clicks meant for what is under it.
        node.scrollAffordanceRects = PerAxis(nil)
        let layout = scrollLayout(of: contentChild, axes: axes,
                                  viewport: Size(width: viewport.width, height: viewport.height),
                                  showIndicators: showIndicators)
        node.scrollLayout = layout

        if axes == [.horizontal, .vertical] {
            renderScrollBothWays(node, content: contentChild, layout: layout, environment: environment,
                                 affordance: affordance, into: &buffer, context: context)
        } else if axes == .horizontal {
            let contentWidth = measureWidth(contentChild)
            guard contentWidth > 0, viewport.width > 0, viewport.height > 0 else { return }

            // Render content into a local buffer at (0,0) with natural width
            var contentBuffer = CellBuffer(width: contentWidth, height: viewport.height)
            let contentRect = Rect(x: 0, y: 0, width: contentWidth, height: viewport.height)
            // Re-stamp the content subtree's Layer-2 rects from the
            // local-buffer origin (0, 0) — the top-level Layout pass
            // placed contentChild at the viewport rect, but the local
            // render is anchored at (0, 0). offsetRects(...) below
            // translates back to screen coords after the content is
            // drawn.
            Layout.measureAndPlace(graph: contentChild, in: contentRect)
            withContentEnvironment(environment) {
                renderNode(contentChild, into: &contentBuffer,
                           context: RenderContext(style: context.style, rect: contentRect))
            }

            // See the vertical branch: drawn, not declared.
            let drawnWidth = lastDrawnColumn(in: contentBuffer).map { $0 + 1 } ?? 0
            node.scrollDrawnExtents.horizontal = drawnWidth
            followAnchor(environment.scrollAnchor?.horizontal.offset(for: viewport.width, in: drawnWidth),
                         of: node, along: .horizontal)
            let offset = node.scrollOffsets.horizontal

            // Blit visible slice: source x range [offset ..< offset+viewportWidth]
            let srcStartX = max(0, offset)
            let srcEndX = min(contentWidth, offset + viewport.width)
            for y in 0..<viewport.height {
                for srcX in srcStartX..<srcEndX {
                    let dstX = viewport.x + (srcX - offset)
                    let dstY = viewport.y + y
                    let cell = contentBuffer[srcX, y]
                    if cell != .empty {
                        buffer[dstX, dstY] = cell
                    }
                }
            }

            // Offset child rects so hit testing works in screen coordinates
            offsetRects(of: contentChild, dx: viewport.x - offset, dy: viewport.y)

            if showIndicators {
                // ◀ when content extends before the viewport's left edge,
                // ▶ when content extends past the right edge. Painted in the
                // first/last cell of the viewport's top row for visibility
                // without stealing a content row.
                if let markers = affordance.glyphs.edgeMarkers {
                    if offset > 0 {
                        buffer[viewport.x, viewport.y] = Cell(character: markers.left, style: affordance.edgeStyle)
                    }
                    if drawnWidth > offset + viewport.width {
                        buffer[viewport.x + viewport.width - 1, viewport.y] = Cell(character: markers.right,
                                                                                   style: affordance.edgeStyle)
                    }
                }

                // Horizontal thumb-track on the bottom row: track across the
                // full width, thumb at the proportional start. Skipped when
                // content fits (scrollbarThumb returns nil). Painted last so
                // it overlays the bottom row's content cells — acceptable
                // since the content row needed to grow above to leave room
                // for the scrollbar visual; the user trades one content row
                // for the affordance.
                if let thumb = scrollbarThumb(viewport: viewport.width,
                                              content: drawnWidth,
                                              offset: offset) {
                    let trackY = viewport.y + viewport.height - 1
                    node.scrollAffordanceRects.horizontal = Rect(x: viewport.x, y: trackY,
                                                                 width: viewport.width, height: 1)
                    for x in 0..<viewport.width {
                        buffer[viewport.x + x, trackY] = Cell(character: affordance.glyphs.horizontalTrack,
                                                              style: affordance.trackStyle)
                    }
                    for i in 0..<thumb.length {
                        buffer[viewport.x + thumb.start + i, trackY] = Cell(character: affordance.glyphs.horizontalThumb,
                                                                            style: affordance.thumbStyle)
                    }
                }
            }

        } else {
            let contentWidth = layout.width
            let contentHeight = measureHeight(contentChild, proposedWidth: contentWidth)
            guard contentHeight > 0, viewport.width > 0, viewport.height > 0 else { return }

            var contentBuffer = CellBuffer(width: contentWidth, height: contentHeight)
            let contentRect = Rect(x: 0, y: 0, width: contentWidth, height: contentHeight)
            // Re-stamp from local-buffer origin (0, 0); offsetRects
            // below translates back to screen coords.
            Layout.measureAndPlace(graph: contentChild, in: contentRect)
            withContentEnvironment(environment) {
                renderNode(contentChild, into: &contentBuffer,
                           context: RenderContext(style: context.style, rect: contentRect))
            }

            // What the content draws, not what it declares. The affordances
            // below answer "is there more to see", and rows padded out by a
            // fixed frame or a trailing spacer are not more to see: a list
            // sitting on its last row kept promising ▼ and kept scrolling into
            // blank space, which reads as a stuck pane rather than as an end.
            let drawnHeight = lastDrawnRow(in: contentBuffer).map { $0 + 1 } ?? 0
            node.scrollDrawnExtents.vertical = drawnHeight
            followAnchor(environment.scrollAnchor?.vertical.offset(for: viewport.height, in: drawnHeight),
                         of: node, along: .vertical)
            let offset = node.scrollOffsets.vertical

            let srcStartY = max(0, offset)
            let srcEndY = min(contentHeight, offset + viewport.height)
            for srcY in srcStartY..<srcEndY {
                for x in 0..<contentWidth {
                    let dstX = viewport.x + x
                    let dstY = viewport.y + (srcY - offset)
                    let cell = contentBuffer[x, srcY]
                    if cell != .empty {
                        buffer[dstX, dstY] = cell
                    }
                }
            }

            offsetRects(of: contentChild, dx: viewport.x, dy: viewport.y - offset)

            if showIndicators {
                // The rightmost column — the right edge keeps the bar out of
                // the way of content readers scanning left-to-right.
                paintBar(.vertical, in: Rect(x: viewport.x + viewport.width - 1, y: viewport.y,
                                             width: 1, height: viewport.height),
                         offset: offset, drawn: drawnHeight, affordance: affordance, of: node, into: &buffer)
            }
        }
    }

    /// Render a scroll view that scrolls both ways: the content laid out at
    /// its natural width — or the viewport's, when that is wider — and the
    /// height it takes there, then the slice at both offsets.
    ///
    /// Each axis that overflows gets a bar in a row or column of its own,
    /// rather than one painted over the content's last, so the last line
    /// and column can still be scrolled into sight. The corner where the
    /// two bars meet belongs to neither and stays blank.
    private static func renderScrollBothWays(_ node: AttributeNode, content contentChild: AttributeNode,
                                             layout: ScrollLayout, environment: EnvironmentValues,
                                             affordance: ScrollAffordance,
                                             into buffer: inout CellBuffer, context: RenderContext) {
        let viewport = context.rect
        let visible = layout.visible
        let contentHeight = measureHeight(contentChild, proposedWidth: layout.width)
        guard layout.width > 0, contentHeight > 0, visible.width > 0, visible.height > 0 else { return }

        var contentBuffer = CellBuffer(width: layout.width, height: contentHeight)
        let contentRect = Rect(x: 0, y: 0, width: layout.width, height: contentHeight)
        Layout.measureAndPlace(graph: contentChild, in: contentRect)
        withContentEnvironment(environment) {
            renderNode(contentChild, into: &contentBuffer,
                       context: RenderContext(style: context.style, rect: contentRect))
        }

        // Drawn, not declared, on both axes: see the vertical branch.
        let drawn = PerAxis(horizontal: lastDrawnColumn(in: contentBuffer).map { $0 + 1 } ?? 0,
                            vertical: lastDrawnRow(in: contentBuffer).map { $0 + 1 } ?? 0)
        node.scrollDrawnExtents = PerAxis(horizontal: drawn.horizontal, vertical: drawn.vertical)
        let anchor = environment.scrollAnchor
        followAnchor(anchor?.horizontal.offset(for: visible.width, in: drawn.horizontal),
                     of: node, along: .horizontal)
        followAnchor(anchor?.vertical.offset(for: visible.height, in: drawn.vertical),
                     of: node, along: .vertical)
        let offset = node.scrollOffsets

        for y in 0..<visible.height {
            let srcY = y + offset.vertical
            guard srcY >= 0, srcY < contentHeight else { continue }
            for x in 0..<visible.width {
                let srcX = x + offset.horizontal
                guard srcX >= 0, srcX < layout.width else { continue }
                let cell = contentBuffer[srcX, srcY]
                if cell != .empty {
                    buffer[viewport.x + x, viewport.y + y] = cell
                }
            }
        }

        offsetRects(of: contentChild, dx: viewport.x - offset.horizontal, dy: viewport.y - offset.vertical)

        if visible.width < viewport.width {
            paintBar(.vertical, in: Rect(x: viewport.x + visible.width, y: viewport.y,
                                         width: 1, height: visible.height),
                     offset: offset.vertical, drawn: drawn.vertical, affordance: affordance,
                     of: node, into: &buffer)
        }
        if visible.height < viewport.height {
            paintBar(.horizontal, in: Rect(x: viewport.x, y: viewport.y + visible.height,
                                           width: visible.width, height: 1),
                     offset: offset.horizontal, drawn: drawn.horizontal, affordance: affordance,
                     of: node, into: &buffer)
        }
    }

    /// Paint `axis`'s scrollbar along `track`, a column or a row, and claim
    /// its cells for the pointer.
    ///
    /// An edge marker sits at each end the content continues past —
    /// ▲/▼ or ◀/▶ — and wins its cell; the track and the thumb, placed in
    /// proportion to the offset, fill the rest. Without markers the bar runs
    /// the track's whole length. No track when the content fits.
    private static func paintBar(_ axis: Axis, in track: Rect, offset: Int, drawn: Int,
                                 affordance: ScrollAffordance, of node: AttributeNode,
                                 into buffer: inout CellBuffer) {
        let length = axis == .vertical ? track.height : track.width
        guard length > 0 else { return }
        func paint(_ index: Int, _ character: Character, _ style: Style) {
            if axis == .vertical {
                buffer[track.x, track.y + index] = Cell(character: character, style: style)
            } else {
                buffer[track.x + index, track.y] = Cell(character: character, style: style)
            }
        }
        let markers = affordance.glyphs.edgeMarkers
        let marksStart = markers != nil && offset > 0
        let marksEnd = markers != nil && drawn > offset + length
        if let markers, marksStart {
            paint(0, axis == .vertical ? markers.up : markers.left, affordance.edgeStyle)
        }
        if let markers, marksEnd {
            paint(length - 1, axis == .vertical ? markers.down : markers.right, affordance.edgeStyle)
        }
        guard let thumb = scrollbarThumb(viewport: length, content: drawn, offset: offset) else { return }
        node.scrollAffordanceRects[axis] = track
        let glyphs = affordance.glyphs
        let thumbCells = thumb.start..<(thumb.start + thumb.length)
        for index in 0..<length {
            if (index == 0 && marksStart) || (index == length - 1 && marksEnd) { continue }
            if thumbCells.contains(index) {
                paint(index, axis == .vertical ? glyphs.verticalThumb : glyphs.horizontalThumb,
                      affordance.thumbStyle)
            } else {
                paint(index, axis == .vertical ? glyphs.verticalTrack : glyphs.horizontalTrack,
                      affordance.trackStyle)
            }
        }
    }

    /// The environment a scroll view was declared in. Read from the node, so
    /// `.scrollIndicators`, `.scrollbarStyle` and a theme applied to one pane
    /// reach that pane rather than only working app-wide — the same rule the
    /// focus indicators follow.
    /// Run `body`, which renders a scroll view's content, under that view's
    /// environment without its visibility action: the action asks about this
    /// scroll view, and a nested one inheriting it would answer with its own,
    /// different set. Free unless the action is set.
    private static func withContentEnvironment(_ environment: EnvironmentValues, _ body: () -> Void) {
        guard environment.scrollTargetVisibility != nil else { return body() }
        var content = environment
        content.scrollTargetVisibility = nil
        GraphContext.$currentEnvironment.withValue(content, operation: body)
    }

    static func scrollEnvironment(of node: AttributeNode) -> EnvironmentValues {
        node._resolvedEnv ?? GraphContext.currentEnvironment ?? EnvironmentValues()
    }

    /// Everything a scroll view needs to draw its affordances, resolved once
    /// per render from its environment.
    ///
    /// The thumb and edge markers take the theme's active-border colour — the
    /// bar stands where a container's border would, and the thumb is its
    /// active part — and stay bold: a grey indicator was too quiet in use,
    /// and clipped content got mistaken for missing content. The track
    /// recedes as a separator.
    struct ScrollAffordance {
        let isVisible: Bool
        let glyphs: ScrollbarStyle
        let edgeStyle: Style
        let thumbStyle: Style
        let trackStyle: Style

        init(environment: EnvironmentValues, node: AttributeNode) {
            let theme = environment.theme
            isVisible = showsIndicators(node, in: environment)
            glyphs = environment.scrollbarStyle
            edgeStyle = Style(foreground: theme.borderActive, background: nil,
                              bold: true, italic: false, underline: false)
            thumbStyle = edgeStyle
            trackStyle = Style(foreground: theme.separator, background: nil,
                               bold: false, italic: false, underline: false)
        }
    }

    /// Whether a scroll view draws its bars. The view's own
    /// `showsIndicators: false` is nearer to it than any modifier and wins;
    /// `true` leaves it to `.scrollIndicators(_:)`.
    static func showsIndicators(_ node: AttributeNode, in environment: EnvironmentValues) -> Bool {
        node.scrollShowsIndicators && environment.scrollIndicators == .visible
    }

    /// How a scroll view along `axes` lays `content` out in `viewport`.
    static func scrollLayout(of content: AttributeNode, axes: Axis.Set, viewport: Size,
                             showIndicators: Bool) -> ScrollLayout {
        if axes == [.horizontal, .vertical] {
            return bothWaysLayout(of: content, viewport: viewport, showIndicators: showIndicators)
        }
        if axes == .horizontal {
            return ScrollLayout(viewport: viewport, width: 0, visible: viewport)
        }
        let width = verticalContentWidth(of: content,
                                         viewport: Rect(x: 0, y: 0, width: viewport.width, height: viewport.height),
                                         showIndicators: showIndicators)
        return ScrollLayout(viewport: viewport, width: width,
                            visible: Size(width: width, height: viewport.height))
    }

    /// The both-ways layout: which bars show, and the width the content is
    /// laid out at once they have.
    ///
    /// A bar shows when its axis overflows what the other bar leaves, so
    /// one bar can bring on the other: content one row too tall takes a
    /// column for its bar, and then may be one column too wide. Each pass
    /// only adds bars, so it settles in at most three.
    private static func bothWaysLayout(of content: AttributeNode, viewport: Size,
                                       showIndicators: Bool) -> ScrollLayout {
        let naturalWidth = measureWidth(content)
        var bars = PerAxis(false)
        while true {
            let visible = Size(width: max(0, viewport.width - (bars.vertical ? 1 : 0)),
                               height: max(0, viewport.height - (bars.horizontal ? 1 : 0)))
            let width = max(naturalWidth, visible.width)
            let layout = ScrollLayout(viewport: viewport, width: width, visible: visible)
            guard showIndicators else { return layout }
            let needed = PerAxis(
                horizontal: bars.horizontal || (viewport.height > 1 && naturalWidth > visible.width),
                vertical: bars.vertical
                    || (viewport.width > 1 && measureHeight(content, proposedWidth: width) > visible.height))
            if needed == bars { return layout }
            bars = needed
        }
    }

    /// The width a vertical scroll view lays its content out at.
    ///
    /// The scrollbar is painted in the viewport's last column, so content laid
    /// out across the full width loses that column whenever the bar shows — the
    /// last character of a full-width line, or the `…` a truncated line ends
    /// on. The bar shows only when the content overflows, so overflowing content
    /// gives the bar its column, the way a classic scrollbar does; content that
    /// fits keeps the full width. Narrowing cannot make overflowing content fit
    /// (a narrower proposal only wraps more), so the decision is stable.
    static func verticalContentWidth(of content: AttributeNode, viewport: Rect,
                                     showIndicators: Bool) -> Int {
        guard showIndicators, viewport.width > 1,
              measureHeight(content, proposedWidth: viewport.width) > viewport.height
        else { return viewport.width }
        return viewport.width - 1
    }

    /// Mark a view that sits flush against the left edge by inverting its
    /// first column: the focus colour becomes the background, so the cell
    /// reads as a marked cell while the character it holds survives.
    private static func highlightFirstColumn(of node: AttributeNode, style: Style,
                                             into buffer: inout CellBuffer) {
        let rect = node.rect
        guard rect.width > 0, rect.x >= 0, rect.x < buffer.width else { return }
        let startY = max(0, min(rect.y, buffer.height))
        let endY = max(startY, min(rect.y + rect.height, buffer.height))
        let marked = Style(foreground: .black, background: style.foreground,
                           bold: style.bold, italic: false, underline: false)
        // Restyled in place: a fresh cell would turn a wide glyph's
        // continuation into a space and erase the glyph it belongs to.
        for y in startY..<endY {
            buffer[rect.x, y].style = marked
        }
    }

    /// The last row of a freshly rendered content buffer that drew anything,
    /// or nil when nothing did. Scans upward, so the common case — content
    /// that fills its buffer — stops on the first row it looks at.
    private static func lastDrawnRow(in buffer: CellBuffer) -> Int? {
        for y in stride(from: buffer.height - 1, through: 0, by: -1) {
            for x in 0..<buffer.width where buffer[x, y] != .empty {
                return y
            }
        }
        return nil
    }

    /// Put a scroll node where its anchor holds it — `anchored`, the offset
    /// the anchor names for this frame's content, or nil without an anchor.
    ///
    /// The node follows while its offset is still where the anchor put it
    /// last frame: content that grows moves the anchor and the viewport with
    /// it. Any other offset was set by the reader — a wheel, a key, the
    /// scrollbar — and is left alone, until they scroll back to where the
    /// anchor is. A first frame has nothing to compare and opens there.
    private static func followAnchor(_ anchored: Int?, of node: AttributeNode, along axis: Axis) {
        guard let anchored else {
            node.scrollAnchoredOffsets[axis] = nil
            return
        }
        if node.scrollAnchoredOffsets[axis].map({ $0 == node.scrollOffsets[axis] }) ?? true {
            node.scrollOffsets[axis] = anchored
        }
        node.scrollAnchoredOffsets[axis] = anchored
    }

    /// The horizontal twin of `lastDrawnRow`.
    private static func lastDrawnColumn(in buffer: CellBuffer) -> Int? {
        for x in stride(from: buffer.width - 1, through: 0, by: -1) {
            for y in 0..<buffer.height where buffer[x, y] != .empty {
                return x
            }
        }
        return nil
    }

    static func renderZStack(_ children: [AttributeNode],
                             into buffer: inout CellBuffer, context: RenderContext) {
        // Layer 2: `Layout.stacked` stamped each child's rect at the size it
        // claims. Render reads them — last child wins on overlapping cells,
        // and only on the cells it covers.
        for child in children {
            var childCtx = context
            childCtx.rect = child.rect
            renderNode(child, into: &buffer, context: childCtx)
        }
    }

    // MARK: - Scroll-to-Focused

    /// Adjust scroll offsets on all scroll containers that enclose the focused node.
    ///
    /// Strategy: find the focused node, walk UP to find scroll ancestors.
    /// For each scroll ancestor, compute the focused node's position within the
    /// scroll content using measurements, then adjust offset to keep it visible.
    ///
    /// Must run AFTER graph update, BEFORE render — render uses scrollOffset.
    public static func adjustScrollForFocus(root: AttributeNode?, focusedID: NodeID?,
                                            viewportWidth: Int, viewportHeight: Int) {
        guard let root, let focusedID else { return }
        guard let focusedNode = findNode(focusedID, in: root) else { return }

        // Walk up from focused node to find scroll container ancestors
        var current = focusedNode
        while let parent = current.parent {
            if let content = ScrollContent(of: parent, environment: scrollEnvironment(of: parent),
                                           fallback: Size(width: viewportWidth, height: viewportHeight)),
               let placement = content.position(of: focusedID) {
                adjustScrollOffset(node: parent, content: content, showing: placement)
            }
            current = parent
        }
    }

    /// Adjust scroll offsets on every scroll container whose resolved env
    /// has `scrollTargetID` set. Walks each scroll container's subtree to
    /// find the descendant tagged with `.id(matching)` and runs the same
    /// position math as `adjustScrollForFocus` to keep that node visible.
    ///
    /// Independent of keyboard focus — this is the SwiftUI
    /// `.scrollPosition(id:)` path. Runs as a sibling pass; either path
    /// (focus-driven OR target-driven) may set the offset, last writer
    /// wins per scroll container per frame. In practice they don't
    /// conflict: `.scrollPosition(id:)` is opt-in, and apps using it
    /// know they're driving scroll explicitly.
    ///
    /// Must run AFTER graph update, BEFORE render — render uses scrollOffset.
    public static func adjustScrollForExplicitTarget(root: AttributeNode?,
                                                     viewportWidth: Int, viewportHeight: Int) {
        guard let root else { return }
        adjustScrollForExplicitTargetWalk(root, viewportWidth: viewportWidth, viewportHeight: viewportHeight)
    }

    private static func adjustScrollForExplicitTargetWalk(_ node: AttributeNode,
                                                          viewportWidth: Int,
                                                          viewportHeight: Int,
                                                          env: EnvironmentValues = EnvironmentValues()) {
        // Apply this node's env contribution before recursing — env
        // modifiers stack as we descend. Mirrors the render walk's
        // environment propagation, except we compute it in one pass
        // here instead of relying on `_resolvedEnv` (which is only
        // populated during render — but the scroll-adjust pass runs
        // BEFORE render, so the cache is one frame stale or absent).
        var currentEnv = env
        if case .modifier(.environment(let apply)) = node.kind {
            apply(&currentEnv)
        }

        // Is this a scroll container with an explicit target ID set?
        let fallback = Size(width: viewportWidth, height: viewportHeight)
        let isScroll = if case .layout(let info) = node.kind, case .scroll = info.kind { true } else { false }
        if let targetID = currentEnv.scrollTargetID,
           let contentChild = isScroll ? node.children.first : nil,
           let targetNode = findExplicitlyIDedNode(in: contentChild, matching: targetID.id),
           let content = ScrollContent(of: node, environment: currentEnv, fallback: fallback),
           let placement = content.position(of: targetNode.id) {
            adjustScrollOffset(node: node, content: content, showing: placement)
        }
        if isScroll, let position = currentEnv.scrollPosition {
            followScrollPosition(position, of: node) {
                ScrollContent(of: node, environment: currentEnv, fallback: fallback)
            }
        }
        // Recurse — nested ScrollViews may each have their own target.
        for child in node.children {
            adjustScrollForExplicitTargetWalk(child,
                                              viewportWidth: viewportWidth,
                                              viewportHeight: viewportHeight,
                                              env: currentEnv)
        }
    }

    /// Tell each `.onScrollTargetVisibilityChange` which of its scroll view's
    /// tagged views the reader can see, when that has changed since it was
    /// last told.
    ///
    /// Runs once a frame is drawn: a tail anchor settles a scroll view's
    /// offset during render, and the content's rects are on screen then, so
    /// what a tagged view shows is its rect's overlap with the viewport —
    /// measured as laid out, at the width it wraps at. Render itself stays a
    /// draw; the app's action runs here, and what it changes is drawn next.
    /// The environment each scroll view saw is the one render stamped on it.
    public static func reportScrollTargetVisibility(root: AttributeNode?) {
        guard let root else { return }
        if case .layout(let info) = root.kind,
           case .scroll(let axes) = info.kind,
           let visibility = root._resolvedEnv?.scrollTargetVisibility,
           let content = root.children.first
        {
            reportVisibleTargets(visibility, of: root, axes: axes, content: content)
        }
        for child in root.children {
            reportScrollTargetVisibility(root: child)
        }
    }

    /// A view's share is what shows of it along each axis the view scrolls,
    /// multiplied: on both axes, the share of its area. The viewport is what
    /// the bars leave of the scroll view.
    private static func reportVisibleTargets(_ visibility: ScrollTargetVisibility, of node: AttributeNode,
                                             axes: Axis.Set, content: AttributeNode) {
        let visible = node.scrollLayout?.visible
        let viewport = Rect(x: node.rect.x, y: node.rect.y,
                            width: visible?.width ?? node.rect.width,
                            height: visible?.height ?? node.rect.height)
        var seen: [AnyHashable] = []
        forEachTaggedView(in: content) { id, rect in
            let shown = rect.intersected(with: viewport)
            let share = axes.members.reduce(1.0) { share, axis in
                let (shownSize, size) = axis == .horizontal
                    ? (shown.width, rect.width)
                    : (shown.height, rect.height)
                return shownSize > 0 ? share * Double(shownSize) / Double(size) : 0
            }
            if share > 0, share >= visibility.threshold {
                seen.append(id)
            }
        }
        guard seen != node.scrollVisibleSeen else { return }
        node.scrollVisibleSeen = seen
        visibility.report(seen)
    }

    /// Every `.id(_:)`-tagged view under `node` with its drawn rect, in
    /// order, stopping at a nested scroll view, whose tags are its own.
    private static func forEachTaggedView(in node: AttributeNode, _ body: (AnyHashable, Rect) -> Void) {
        if case .layout(let info) = node.kind, case .scroll = info.kind { return }
        if case .modifier(.explicitID(let id)) = node.kind {
            body(id, node.rect)
        }
        for child in node.children {
            forEachTaggedView(in: child, body)
        }
    }

    /// Locate the node directly beneath an `.id(matching)` modifier in
    /// `subtree`. Returns the modifier's child (the tagged content)
    /// whose position the renderer can compute against the scroll axis.
    /// `nil` when no matching tag exists.
    private static func findExplicitlyIDedNode(in subtree: AttributeNode,
                                                matching targetID: AnyHashable) -> AttributeNode? {
        if case .modifier(.explicitID(let id)) = subtree.kind, id == targetID {
            // .id() wraps a single child — that's the node whose
            // position we want to bring into view.
            return subtree.children.first ?? subtree
        }
        for child in subtree.children {
            if let found = findExplicitlyIDedNode(in: child, matching: targetID) {
                return found
            }
        }
        return nil
    }

    /// Keep a scroll node and its `.scrollPosition(id:anchor:)` binding in
    /// agreement, in whichever direction the last change ran.
    ///
    /// A bound id other than the one last agreed on was set by the app: the
    /// view it names is scrolled to. Otherwise an offset other than the one
    /// last agreed on was set by the reader — a wheel, a key, the scrollbar,
    /// focus moving — and the id of the view now at the anchor is written
    /// back. Neither changed, nothing moves: the binding is not re-applied,
    /// which is what lets a reader scroll away from the view it names.
    private static func followScrollPosition(_ position: ScrollPositionBinding, of node: AttributeNode,
                                             content makeContent: () -> ScrollContent?) {
        let bound = position.get()
        if let seen = node.scrollPositionSeen, seen.id == bound {
            guard node.scrollOffsets != seen.offsets, let content = makeContent() else { return }
            let reported = taggedID(at: node.scrollOffsets, anchor: position.anchor, content: content)
            node.scrollPositionSeen = (reported, node.scrollOffsets)
            if reported != bound { position.set(reported) }
            return
        }
        if let bound, let content = makeContent(),
           let target = findExplicitlyIDedNode(in: content.root, matching: bound),
           let placement = content.position(of: target.id) {
            if let anchor = position.anchor {
                // Where the view sits in the viewport is where an anchor places
                // a view of its size there — the alignment arithmetic layout
                // uses, run backwards to an offset.
                for axis in content.scrolledAxes {
                    let (start, size) = placement[axis]
                    let viewportSize = content.viewportSize(axis)
                    let inset = axis == .horizontal
                        ? anchor.horizontal.offset(for: size, in: viewportSize)
                        : anchor.vertical.offset(for: size, in: viewportSize)
                    node.scrollOffsets[axis] = max(0, min(start - inset, content.total(axis) - viewportSize))
                }
            } else {
                adjustScrollOffset(node: node, content: content, showing: placement)
            }
        }
        node.scrollPositionSeen = (bound, node.scrollOffsets)
    }

    /// The id of the tagged view at `anchor` in a viewport scrolled to
    /// `offsets` — the top-leading corner without an anchor. The innermost
    /// tag covering that point wins; where none covers it (a header between
    /// tagged rows), the next tagged view after it in reading order, then
    /// the last before it.
    private static func taggedID(at offsets: PerAxis<Int>, anchor: Alignment?,
                                 content: ScrollContent) -> AnyHashable? {
        let axes = content.scrolledAxes
        var point = offsets
        if let anchor {
            for axis in axes {
                point[axis] += axis == .horizontal
                    ? anchor.horizontal.offset(for: 1, in: content.viewportSize(axis))
                    : anchor.vertical.offset(for: 1, in: content.viewportSize(axis))
            }
        }
        let extents = content.taggedExtents()
        if let covering = extents.last(where: { extent in
            axes.allSatisfy { extent.spans[$0].contains(point[$0]) }
        }) {
            return covering.id
        }
        // Reading order: down first, then across.
        let after = extents.first { extent in
            for axis in axes.reversed() {
                let span = extent.spans[axis]
                if span.lowerBound > point[axis] { return true }
                if !span.contains(point[axis]) { return false }
            }
            return false
        }
        return after?.id ?? extents.last?.id
    }

    /// Adjust a scroll node's offsets by the least that shows the placed
    /// view, along each axis the node scrolls.
    private static func adjustScrollOffset(node: AttributeNode, content: ScrollContent,
                                           showing placement: PerAxis<(start: Int, size: Int)>) {
        for axis in content.scrolledAxes {
            let viewportSize = content.viewportSize(axis)
            guard viewportSize > 0 else { continue }
            let totalContent = content.total(axis)

            // Content fits in viewport — no scroll needed
            guard totalContent > viewportSize else {
                node.scrollOffsets[axis] = 0
                continue
            }

            let (start, size) = placement[axis]
            var offset = node.scrollOffsets[axis]
            // Past the trailing edge, scroll forward; before the leading
            // edge, back — the leading edge wins a view larger than the
            // viewport.
            if start + size > offset + viewportSize {
                offset = start + size - viewportSize
            }
            if start < offset {
                offset = start
            }
            node.scrollOffsets[axis] = max(0, min(offset, totalContent - viewportSize))
        }
    }

    /// Find a node by ID via tree walk.
    private static func findNode(_ id: NodeID, in node: AttributeNode) -> AttributeNode? {
        if node.id == id { return node }
        for child in node.children {
            if let found = findNode(id, in: child) { return found }
        }
        return nil
    }

    // MARK: - Modifiers

    static func renderModifier(_ node: AttributeNode, effect: ModifierEffect, into buffer: inout CellBuffer, context: RenderContext) {
        var ctx = context
        guard let child = node.children.first else { return }

        switch effect {
        case .foreground(let color):
            if !node.foregroundYieldsToStated || ctx.style.foreground == nil {
                ctx.style.foreground = color
            }
            renderNode(child, into: &buffer, context: ctx)

        case .background(let color):
            if let color {
                ctx.style.background = color
            }
            renderNode(child, into: &buffer, context: ctx)

        case .bold:
            ctx.style.bold = true
            renderNode(child, into: &buffer, context: ctx)

        case .italic:
            ctx.style.italic = true
            renderNode(child, into: &buffer, context: ctx)

        case .underline:
            ctx.style.underline = true
            renderNode(child, into: &buffer, context: ctx)

        case .padding:
            // Layer 2: Layout has pre-stamped child.rect with the
            // padding inset. Render reads it and passes through —
            // no rect computation here.
            ctx.rect = child.rect
            renderNode(child, into: &buffer, context: ctx)

        case .border(let style, let color, let edges):
            // Border edges draw at the modifier node's OUTER rect
            // (`ctx.rect`); the child draws inside the inset rect
            // that Layout already stamped on `child.rect`.
            renderBorder(style, color: color, edges: edges, into: &buffer, context: ctx)
            ctx.rect = child.rect
            renderNode(child, into: &buffer, context: ctx)

        case .frame:
            // Layer 2: Layout has pre-stamped child.rect with the
            // frame's clamped dimensions. Render passes the resolved
            // rect through unchanged.
            ctx.rect = child.rect
            renderNode(child, into: &buffer, context: ctx)

        case .flexible:
            // The flex modifier itself doesn't transform the rect —
            // the parent stack's flex distribution already allocated
            // the right rect when it saw `.flexible(matchingAxis)` in
            // `isFlexChild` / `isVFlexChild`. Just render the wrapped
            // child into the rect we were given.
            renderNode(child, into: &buffer, context: ctx)

        case .explicitID:
            renderNode(child, into: &buffer, context: ctx)

        case .overlay(let alignment):
            renderLayered(node, base: child, alignment: alignment, into: &buffer, context: ctx)

        case .backgroundView(let alignment):
            renderLayered(node, base: child, alignment: alignment, into: &buffer, context: ctx)

        case .focusable:
            // isFocusable is set during graph construction; the focus ring is
            // drawn after the main pass. What a focusable sets is whether it
            // holds focus, which its content's environment snapshot carries.
            var newEnv = GraphContext.currentEnvironment ?? EnvironmentValues()
            node.applyEnvironment(to: &newEnv)
            withUnsafeMutablePointer(to: &buffer) { bufPtr in
                GraphContext.$currentEnvironment.withValue(newEnv) {
                    renderNode(child, into: &bufPtr.pointee, context: ctx)
                }
            }

        case .focusScope, .prefersDefaultFocus:
            // Scope ids are stamped on focusable descendants during construction.
            // No visual effect — navigation-only modifier.
            renderNode(child, into: &buffer, context: ctx)

        case .onKeyPress:
            // Handler is registered on FocusEngine during graph update,
            // not during rendering. Just pass through — unless the node is
            // a layout modifier's, which rides on this effect.
            switch node.carriedEffect {
            case .offset, .fixedSize:
                // Layout stamped the child where it is drawn, moved or at
                // its ideal size, which may run past this node's slot.
                ctx.rect = child.rect
                renderUnclipped(child, into: &buffer, context: ctx)
            case .colorCycle(let cycle):
                renderColorCycle(cycle, node: node, child: child, into: &buffer, context: ctx)
            case .hidden, .priority, nil:
                // A hidden node never gets here: `renderNode` stops at it.
                // A priority is read by the stack around it.
                renderNode(child, into: &buffer, context: ctx)
            }

        case .onAppear:
            renderNode(child, into: &buffer, context: ctx)

        case .onChange:
            // Comparison + dispatch happens in the graph layer during update
            // (see `FocusGraphIntegration.fireLifecycleIfNeeded`). The
            // renderer is a pass-through.
            renderNode(child, into: &buffer, context: ctx)

        case .onDisappear:
            // Removal-time hook — the closure is captured on the node and
            // invoked from `AttributeGraph` when the node leaves the tree.
            // The renderer is a pass-through.
            renderNode(child, into: &buffer, context: ctx)

        case .task:
            // The work is started on the node during construct/update and
            // cancelled when the node leaves the tree; drawing is unaffected.
            renderNode(child, into: &buffer, context: ctx)

        case .onClick:
            renderNode(child, into: &buffer, context: ctx)

        case .onHover:
            renderNode(child, into: &buffer, context: ctx)

        case .onPaste:
            renderNode(child, into: &buffer, context: ctx)

        case .actions:
            // ActionScope is captured on the modifier node during build
            // (see `FocusGraphIntegration.registerIfNeeded`). The
            // renderer is a pass-through; the input dispatcher walks
            // node._actionScope during event routing.
            renderNode(child, into: &buffer, context: ctx)

        case .environment:
            // Push a modified EnvironmentValues for the duration of this
            // subtree. Descendants read via `GraphContext.currentEnvironment`
            // (e.g. `GraphMeasurer.computeHeight` consulting `textWrap`).
            // `withValue` automatically restores the prior binding on
            // closure exit so sibling subtrees observe their own
            // settings. The `withUnsafeMutablePointer` dance lets the
            // recursive `renderNode` keep its `inout buffer` parameter
            // across the @TaskLocal closure boundary.
            var newEnv = GraphContext.currentEnvironment ?? EnvironmentValues()
            node.applyEnvironment(to: &newEnv)
            withUnsafeMutablePointer(to: &buffer) { bufPtr in
                GraphContext.$currentEnvironment.withValue(newEnv) {
                    renderNode(child, into: &bufPtr.pointee, context: ctx)
                }
            }

        case .modal:
            // The base only: what it presents is drawn once the tree is
            // done, by `render` — a dialog over the whole screen, an
            // inspector in the column taken off this node's trailing edge.
            var baseContext = ctx
            baseContext.rect.width -= Layout.inspectorColumn(of: node, outerWidth: ctx.rect.width)
            renderNode(child, into: &buffer, context: baseContext)
        }

        if effect.isWhereItsContentIs {
            node.rect = child.rect
        }
    }

    /// Draw `child`, then its colours where the cycle has moved them to now,
    /// and ask for the frame they next move in. A node that is not drawn
    /// asks for none; drawn again, it goes on from where it was.
    private static func renderColorCycle(_ cycle: ColorCycle, node: AttributeNode, child: AttributeNode,
                                         into buffer: inout CellBuffer, context: RenderContext) {
        let scheduler = GraphContext.currentEnvironment?.timelineScheduler
        if cycle.moves, let scheduler {
            let now = scheduler.now()
            // A clock set back moves nothing, rather than the ring backward.
            let elapsed = node.timelineDate.map { max(0, now.timeIntervalSince($0)) } ?? 0
            node.colorCyclePhase = cycle.phase(after: elapsed, from: node.colorCyclePhase)
            node.timelineDate = now
            scheduler.requestFrame(for: node, minimumInterval: cycle.interval)
        } else {
            node.timelineDate = nil
            scheduler?.cancel(node)
        }
        let before = buffer.cells(in: context.rect)
        renderNode(child, into: &buffer, context: context)
        cycle.recolor(&buffer, in: context.rect, since: before, phase: node.colorCyclePhase)
    }

    /// Draw `child` free of the clip every rect above it imposes: the
    /// content of a modifier asked to draw it outside its slot. The clip is
    /// there to keep a view's mistakes inside the rect it was given, and
    /// drawing outside is what this content was asked to do — clipped, an
    /// offset view was cut off by the slot it had left, and a `.fixedSize`
    /// text by the slot it was too long for. So neither is a reason for the
    /// debug build's overflow warning, which counts the cells a clip drops:
    /// they drop none. What `child` draws
    /// is still held to its own rect, and to the buffer it is drawn into: a
    /// scroll view's content buffer, a presentation's layer, the screen.
    private static func renderUnclipped(_ child: AttributeNode, into buffer: inout CellBuffer,
                                        context: RenderContext) {
        let enclosing = buffer.clipRect
        buffer.clipRect = nil
        renderNode(child, into: &buffer, context: context)
        buffer.clipRect = enclosing
    }

    private static func compositePresentation(
        _ modalNode: AttributeNode,
        effect: ModifierEffect,
        into buffer: inout CellBuffer
    ) {
        let mw = measureWidth(modalNode)
        let mh = measureHeight(modalNode, proposedWidth: mw)
        let contentWidth = min(mw, buffer.width - 2)
        let contentHeight = min(mh, buffer.height - 2)
        guard contentWidth > 0, contentHeight > 0 else { return }

        #if DEBUG
        // Clipping a modal hides controls that stay focusable, so Tab can
        // reach buttons that were never drawn. Report it rather than letting
        // the dialog quietly lose its footer.
        if mw > contentWidth || mh > contentHeight {
            DebugStream.shared.emitWarning(
                .modalDoesNotFit,
                message: """
                    modal content \(mw)x\(mh) exceeds the \
                    \(buffer.width)x\(buffer.height) terminal and was \
                    clipped to \(contentWidth)x\(contentHeight); \
                    off-screen controls remain focusable
                    """,
                nodeID: String(describing: modalNode.id)
            )
        }
        #endif

        let mx = max(0, (buffer.width - contentWidth) / 2)
        let my = max(0, (buffer.height - contentHeight) / 2)

        let dimLayer = Layer(
            width: buffer.width, height: buffer.height,
            x: 0, y: 0,
            style: .dim(.ansi256(239))
        )

        var modalLayer = Layer(
            width: contentWidth, height: contentHeight,
            x: mx, y: my,
            // Style comes from the effect, not chosen here, so the renderer
            // cannot drift from the presentation's contract.
            style: effect.compositingStyle
        )
        let modalRect = Rect(x: 0, y: 0, width: contentWidth, height: contentHeight)
        let modalContext = RenderContext(style: .plain, rect: modalRect)
        // Re-stamp the modal subtree's Layer-2 rects from (0, 0);
        // offsetRects(...) below translates to screen coords after the modal
        // layer is composited.
        Layout.measureAndPlace(graph: modalNode, in: modalRect)
        renderNode(modalNode, into: &modalLayer.buffer, context: modalContext)

        // Offset resolved rects so hit testing works in screen coordinates
        offsetRects(of: modalNode, dx: mx, dy: my)

        Compositor.composite(layers: [dimLayer, modalLayer], into: &buffer)
    }

    /// A view and the content layered on it, an `.overlay`'s over it or a
    /// background's under it, both in the view's frame. The content is
    /// offered the base's frame and placed at the size it claims there, as
    /// SwiftUI's is — the rule a ZStack places its children by. Handed the
    /// whole frame, a mark in the corner held the pointer across the base,
    /// and its padded row blanked the base beside it. The two are drawn in
    /// `childrenInDrawOrder`, the order the pointer searches in reverse.
    private static func renderLayered(_ node: AttributeNode, base: AttributeNode,
                                      alignment: Alignment,
                                      into buffer: inout CellBuffer, context: RenderContext) {
        guard node.children.count > 1 else {
            renderNode(base, into: &buffer, context: context)
            return
        }
        let decoration = node.children[1]
        var decorationContext = context
        decorationContext.rect = Layout.layered(decoration, over: base, in: context.rect,
                                                alignment: alignment)
        Layout.measureAndPlace(graph: decoration, in: decorationContext.rect)
        for layer in node.childrenInDrawOrder {
            renderNode(layer, into: &buffer, context: layer === decoration ? decorationContext : context)
        }
    }

    /// A menu: at its content's size, with its top-left corner on the cell
    /// it was opened from, as a platform's context menu opens — moved left,
    /// or up, as far as it must to stay on the screen. Nothing is dimmed.
    private static func compositeMenu(_ menu: AttributeNode, at point: Point,
                                      into buffer: inout CellBuffer) {
        let width = min(measureWidth(menu), buffer.width)
        let height = min(measureHeight(menu, proposedWidth: width), buffer.height)
        guard width > 0, height > 0 else { return }
        compositePanel(menu, at: Rect(x: max(0, min(point.x, buffer.width - width)),
                                      y: max(0, min(point.y, buffer.height - height)),
                                      width: width, height: height), into: &buffer)
    }

    /// Draws `content` laid out at `area`'s size into its own layer at
    /// `area`, over the buffer, nothing dimmed: an inspector's column or a
    /// menu.
    private static func compositePanel(_ content: AttributeNode, at area: Rect,
                                       into buffer: inout CellBuffer) {
        var layer = Layer(width: area.width, height: area.height, x: area.x, y: area.y,
                          style: ModifierEffect.modal(isPresented: true).compositingStyle)
        let rect = Rect(x: 0, y: 0, width: area.width, height: area.height)
        Layout.measureAndPlace(graph: content, in: rect)
        renderNode(content, into: &layer.buffer, context: RenderContext(style: .plain, rect: rect))
        offsetRects(of: content, dx: area.x, dy: area.y)
        Compositor.composite(layers: [layer], into: &buffer)
    }

    /// An inspector: in the column taken off the trailing edge of the view
    /// it was declared on, that view's full height, as wide as its content,
    /// with nothing dimmed — the panel sits beside what it presents over
    /// rather than above it. The declaring view's rect is already in screen
    /// coordinates: the walk, scroll views and earlier presentations have
    /// placed it by the time presentations are drawn.
    private static func compositeInspector(_ panel: AttributeNode, into buffer: inout CellBuffer) {
        let screen = Rect(x: 0, y: 0, width: buffer.width, height: buffer.height)
        let area = (panel.parent?.rect ?? screen).intersected(with: screen)
        let width = panel.parent.map { Layout.inspectorColumn(of: $0, outerWidth: area.width) } ?? 0
        guard width > 0, area.height > 0 else { return }
        compositePanel(panel, at: Rect(x: area.x + area.width - width, y: area.y,
                                       width: width, height: area.height), into: &buffer)
    }

    static func renderBorder(_ style: BorderStyle, color: Color?, edges: BorderEdges,
                             into buffer: inout CellBuffer, context: RenderContext) {
        let r = context.rect
        guard !edges.isEmpty, r.width >= 1, r.height >= 1 else { return }
        // A full ring needs room for two opposite edges plus something between;
        // a single edge only needs the one cell it occupies. Guarding on 2x2
        // regardless would silently drop every rail in a one-column frame.
        guard r.width >= edges.horizontalInset, r.height >= edges.verticalInset else { return }

        // A nil colour inherits the surrounding foreground, which is what
        // `.border()` has always done. A supplied colour states the frame
        // independently of its content — the whole point of the parameter.
        var glyphStyle = context.style
        if let color { glyphStyle.foreground = color }

        let rx = r.x, ry = r.y, rw = r.width, rh = r.height
        let maxX = rx + rw - 1, maxY = ry + rh - 1

        let hasTop = edges.contains(.top), hasBottom = edges.contains(.bottom)
        let hasLeading = edges.contains(.leading), hasTrailing = edges.contains(.trailing)

        // Each drawn edge's glyph, nil where the edge is not drawn.
        let top = hasTop ? style.top : nil, bottom = hasBottom ? style.bottom : nil
        let leading = hasLeading ? style.leading : nil, trailing = hasTrailing ? style.trailing : nil

        // Corners belong to whichever edges meet there. With both present the
        // corner glyph joins them; with one, that edge simply runs through, so
        // a lone `.top` is an unbroken rule rather than a rule with corner
        // pieces stuck on its ends.
        func corner(_ both: Character, _ side: Character?, _ end: Character?) -> Character? {
            side != nil && end != nil ? both : side ?? end
        }

        if let glyph = corner(style.topLeft, leading, top) {
            buffer[rx, ry] = Cell(character: glyph, style: glyphStyle)
        }
        if let glyph = corner(style.topRight, trailing, top) {
            buffer[maxX, ry] = Cell(character: glyph, style: glyphStyle)
        }
        if let glyph = corner(style.bottomLeft, leading, bottom) {
            buffer[rx, maxY] = Cell(character: glyph, style: glyphStyle)
        }
        if let glyph = corner(style.bottomRight, trailing, bottom) {
            buffer[maxX, maxY] = Cell(character: glyph, style: glyphStyle)
        }

        // Runs between the corners. The ranges are empty when the rect is only
        // as wide or tall as its own corners, so no bounds guard is needed.
        if top != nil || bottom != nil {
            for x in (rx + 1)..<max(rx + 1, maxX) {
                if let top { buffer[x, ry] = Cell(character: top, style: glyphStyle) }
                if let bottom { buffer[x, maxY] = Cell(character: bottom, style: glyphStyle) }
            }
        }
        if leading != nil || trailing != nil {
            for y in (ry + 1)..<max(ry + 1, maxY) {
                if let leading { buffer[rx, y] = Cell(character: leading, style: glyphStyle) }
                if let trailing { buffer[maxX, y] = Cell(character: trailing, style: glyphStyle) }
            }
        }
    }

    // MARK: - Measurement (delegated to GraphMeasurer)

    /// The subtree's natural width in cells — the measurement pass stacks
    /// use to size fixed children before flex distribution.
    public static func measureWidth(_ node: AttributeNode) -> Int {
        GraphMeasurer.measureWidth(node)
    }

    /// The subtree's natural height in cells at the proposed width —
    /// height is width-dependent because text wraps.
    public static func measureHeight(_ node: AttributeNode, proposedWidth: Int) -> Int {
        GraphMeasurer.measureHeight(node, proposedWidth: proposedWidth)
    }

    // MARK: - Focus Rendering

    /// Draw focus indicators after the main render pass.
    ///
    /// Style is read from the environment. Each of the four styles
    /// has different semantics:
    ///
    /// - `.overlay` — bar at `rect.x - 1` outside the focused view's rect.
    ///   Matches pre-behavior; top-level pass has no clip so the cell
    ///   adjacent to the focused view is overwritten (often a parent's
    ///   border/padding). Best visual for forms.
    /// - `.bar` — bar at `rect.x` INSIDE the focused view's first column.
    ///   Costs the view one cell of content width. Survives rect clipping.
    /// - `.prefix` — framework draws nothing. Views that own a `▸`-style
    ///   prefix (List) render their own focus visual.
    /// - `.none` — no indicator.
    ///
    /// Skips nodes inside scroll containers in `.overlay` mode — scroll
    /// content provides its own affordance and the bar fights with clipping.
    public static func renderFocusIndicators(into buffer: inout CellBuffer, focusEngine: FocusEngine, root: AttributeNode?) {
        guard let root else { return }

        // `.focusIndicator(_:)` is written on a view, so it is read from the
        // view it was written on. Asking the ambient environment instead meant
        // the modifier only ever worked applied globally, and a pane that
        // draws its own focus visual could not opt out of the bar — the same
        // `_resolvedEnv` rule `allowArrowFocusNavigation` and the boundary
        // policy already follow, for the same reason: the TaskLocal binding is
        // bound during a frame's render walk, and this pass runs after it.
        let ambient = GraphContext.currentEnvironment ?? EnvironmentValues()
        func style(for node: AttributeNode) -> FocusIndicatorStyle {
            node._resolvedEnv?.focusIndicatorStyle ?? ambient.focusIndicatorStyle
        }
        // Same rule for colour: the bar belongs to the focused view, so it
        // wears that view's theme.
        func theme(for node: AttributeNode) -> any Theme {
            node._resolvedEnv?.theme ?? ambient.theme
        }

        if let focusedID = focusEngine.keyboardFocusID,
           let node = focusEngine.findNode(id: focusedID, in: root) {
            // A row you can read but not operate says so in its cursor, and
            // says it twice: a lighter glyph as well as a quieter colour.
            // Colour alone is not a signal (HIG, Accessibility: "Don't convey
            // information using color alone"), and this distinction is the
            // only thing telling the user why Enter does nothing here.
            let readOnly = node.isReadOnlyFocus
            let palette = theme(for: node)
            let focusStyle = Style(foreground: readOnly ? palette.foregroundMuted : palette.accent,
                                   background: nil, bold: !readOnly, italic: false, underline: false)
            drawIndicator(node: node, style: style(for: node), glyph: readOnly ? "┆" : "▎",
                          cellStyle: focusStyle, into: &buffer, skipInScroll: true)
        }

        // Mouse hover — a quieter bar, only where it is not also the focus.
        if let hoverID = focusEngine.mouseHoverID,
           hoverID != focusEngine.keyboardFocusID,
           let node = focusEngine.findNode(id: hoverID, in: root) {
            let hoverStyle = Style(foreground: theme(for: node).foregroundMuted, background: nil,
                                   bold: false, italic: false, underline: false)
            drawIndicator(node: node, style: style(for: node), glyph: "▏", cellStyle: hoverStyle,
                          into: &buffer, skipInScroll: true)
        }
    }

    /// Paint a single indicator according to the configured `FocusIndicatorStyle`.
    /// Called for both keyboard focus and mouse hover with different glyphs/styles.
    private static func drawIndicator(node: AttributeNode, style: FocusIndicatorStyle,
                                      glyph: Character, cellStyle: Style,
                                      into buffer: inout CellBuffer, skipInScroll: Bool) {
        switch style {
        case .none, .prefix:
            return

        case .overlay:
            // Outside the focused child's rect — one cell to the left, in the
            // padding a bordered pane already has.
            //
            // A scroll container used to disqualify the node outright. The
            // concern was real but stated too broadly: what fights with a
            // viewport is a bar drawn for a row that has scrolled *out* of it,
            // not the existence of a scroll ancestor. Since every `Form`
            // composes a `ScrollView`, the broad rule left every control in
            // every form unmarked — the focused row was the one thing on
            // screen with nothing to say it had focus. The viewport is a clip
            // below instead.
            let viewport = skipInScroll ? scrollAncestorRect(of: node) : nil
            // A presented modal is a bounded region too, but only its edge
            // cells are at risk: writing left of a control flush against the
            // dialog frame would punch a hole in the border. One cell in from
            // that — ordinary padding — is free, and using it preserves the
            // control's own first column. That matters because `.bar` draws
            // *inside* the rect, so a focused `Button` (`[ label ]`) would
            // otherwise render as `▎ label ]` with its opening bracket gone.
            // Fall back to `.bar` only when the adjacent cell is not blank,
            // rather than dropping the indicator and leaving the control
            // unmarked.
            if node.containmentDepth > 0, !isBlankCellLeftOf(node, in: buffer) {
                drawIndicator(node: node, style: .bar, glyph: glyph,
                              cellStyle: cellStyle, into: &buffer,
                              skipInScroll: skipInScroll)
                return
            }
            let r = node.rect
            let drawX = r.x - 1
            // Column 0 is a cell like any other; refusing it left a view one
            // cell in with no mark at all. A view flush against the left edge
            // has no cell outside itself to use, so it marks its own first
            // column instead — the same fallback the modal-edge case takes.
            // Focus that is nowhere reads as a key that did nothing, and the
            // stop outside a detail pane is exactly where that happens: Tab
            // out of a form looked like a form that traps Tab.
            guard drawX >= 0 else {
                // Nothing outside the view to mark, so mark the view's own
                // first column — by restyling it, not by drawing over it. The
                // glyph would cost the row its first character, and the first
                // character of a row is a letter of the word the user is
                // reading: `Account` marked this way renders as `▎ccount`.
                highlightFirstColumn(of: node, style: cellStyle, into: &buffer)
                return
            }
            // A row scrolled sideways out of its viewport would put the bar in
            // whatever pane sits to the left of this one.
            if let viewport, drawX < viewport.x - 1 { return }
            // Clamp to buffer bounds: focused node may have an off-screen
            // rect (e.g. after a layout rebuild where a child landed below
            // the viewport), in which case `r.y > buffer.height` inverts
            // the range and crashes. Same class of fix as CellBuffer.fill.
            // Inside a scroll container the viewport clamps too, so the part
            // of a half-scrolled row that is drawn is the part that is marked.
            let topLimit = max(0, viewport?.y ?? 0)
            let bottomLimit = min(buffer.height, viewport.map { $0.y + $0.height } ?? buffer.height)
            let startY = max(topLimit, min(r.y, bottomLimit))
            let endY = max(startY, min(r.y + r.height, bottomLimit))
            for y in startY..<endY {
                buffer[drawX, y] = Cell(character: glyph, style: cellStyle)
            }

        case .bar:
            // Inside the focused view's first column. No scroll-ancestor
            // exclusion needed — .bar is always inside the rect, so the
            // clip that enforces scroll viewports accepts it.
            let r = node.rect
            guard r.width > 0, r.x >= 0, r.x < buffer.width else { return }
            let startY = max(0, min(r.y, buffer.height))
            let endY = max(startY, min(r.y + r.height, buffer.height))
            for y in startY..<endY {
                buffer[r.x, y] = Cell(character: glyph, style: cellStyle)
            }
        }
    }

    /// Whether every cell immediately left of `node`'s rect is blank, i.e. the
    /// indicator can be drawn there without overwriting a border, a sibling,
    /// or a parent's chrome. Checked against what has already been composited
    /// rather than inferred from the tree — the neighbouring cell may belong
    /// to any ancestor, and the rendered buffer is the only place that is
    /// known for certain.
    private static func isBlankCellLeftOf(_ node: AttributeNode, in buffer: CellBuffer) -> Bool {
        let r = node.rect
        let x = r.x - 1
        guard x >= 0, x < buffer.width else { return false }
        let startY = max(0, min(r.y, buffer.height))
        let endY = max(startY, min(r.y + r.height, buffer.height))
        guard startY < endY else { return false }
        // A continuation holds a space but is half of the glyph to its
        // left, which drawing over it would erase.
        for y in startY..<endY where buffer[x, y].character != " " || buffer[x, y].isContinuation {
            return false
        }
        return true
    }

    /// Find the nearest scroll ancestor's viewport rect for clipping focus indicators.
    private static func scrollAncestorRect(of node: AttributeNode) -> Rect? {
        var current = node.parent
        while let p = current {
            if case .layout(let info) = p.kind, case .scroll = info.kind {
                return p.rect
            }
            current = p.parent
        }
        return nil
    }

    // MARK: - Rect Offset (for modal hit testing)

    /// Offset resolved rects of a subtree so hit testing works in screen coordinates.
    /// Modal content is rendered into a local buffer at (0,0) but composited at (dx,dy).
    static func offsetRects(of node: AttributeNode, dx: Int, dy: Int) {
        node.rect.x += dx
        node.rect.y += dy
        // A presentation declared in here is placed when it is drawn.
        let presented = node.presentedContent
        for child in node.children where child !== presented {
            offsetRects(of: child, dx: dx, dy: dy)
        }
    }
}
