/// Layout phase — measures the graph and places it within an
/// allocated rect. Runs between reconcile (`AttributeGraph.update`)
/// and render (`GraphRenderer.render`), and owns the *mutating* parts
/// of the per-frame pipeline:
///
/// 1. Walks the graph applying layout primitives (VStack distributes
///    height, HStack distributes width, etc.) and stamps each node's
///    `rect` for the upcoming render.
/// 2. Invokes every `GeometryReader` rebuilder with the resolved
///    rect's size. The rebuilder reconciles its child subtree
///    against the live size.
///
/// After `measureAndPlace` returns, `GraphRenderer.render` can run as
/// a pure draw — read rects, write cells, no graph mutation. The
/// reviewer flagged the old design (`render` invoking the rebuilder
/// directly) as a phase-separation violation; this layer fixes that.
///
/// Layer 2 (this file) owns rect-arithmetic primitives:
///
///   - Modifier rect transforms — padding (inset by amount), border
///     (inset by 1), frame (clamp dimensions).
///   - ZStack — each child at the size it claims, aligned in the stack.
///   - Overlay / background-view — the content placed over or under the
///     base by the ZStack's rule.
///
/// Layer 3 (still on `GraphRenderer.renderLayout` until extracted)
/// owns flex distribution:
///
///   - VStack / HStack — flex weighting + per-child rect along the
///     stack axis.
///   - ScrollView — content-buffer sizing + scroll-offset blit.
///   - Modal — content centering.
///
/// The split lines up with risk: Layer 2 is pure rect arithmetic
/// (easy to verify per-primitive at the layout level). Layer 3 needs
/// flex measurement + env stacking + scroll content sizing (the
/// dependency that bit an earlier attempt). Layer 3 lands when its
/// own slice ships.
///
/// Isolation: Layout is non-isolated to match `GraphRenderer`. Both run
/// on the thread that owns the graph they are given — the main actor for
/// the runtime's, the caller's for `TerminalApp.print` — and keep no state
/// of their own between calls.
public enum Layout {

    /// Measure and place the graph rooted at `node` within `rect`.
    /// Recursively walks the tree, applying layout to children
    /// according to each node's kind, and firing GeometryReader
    /// rebuilders with the size each one was placed at.
    ///
    /// This is the runtime path; tests use it directly via the same
    /// public surface to pin the phase contract.
    public static func measureAndPlace(graph node: AttributeNode, in rect: Rect) {
        if node.isHeldOutOfWindow {
            node.rect = Rect(x: rect.x, y: rect.y, width: 0, height: 0)
            return
        }
        // A hidden view is not laid out inside its space: nothing in it is
        // drawn, and an empty rect on every node keeps the pointer out.
        if node.isHidden {
            collapse(node, at: rect)
            return
        }
        node.rect = rect

        switch node.kind {
        case .primitive:
            return  // primitives have no descendants requiring layout

        case .layout(let info):
            placeLayout(node, info: info, in: rect)

        case .modifier(let effect):
            placeModifier(node, effect: effect, in: rect)

        case .viewBody:
            // GeometryReader is a viewBody node carrying a
            // `geometryRebuilder` closure. Fire it with the allocated
            // rect's size so the child subtree is reconciled now,
            // outside the render phase. Non-GR viewBody nodes have
            // a nil rebuilder; the recursion still descends so any
            // nested GR finds its rect.
            if let rebuild = node.geometryRebuilder {
                let size = Size(width: rect.width, height: rect.height)
                rebuild(size, node)
                node._lastLaidOutSize = size
            } else if let rebuild = node.rowWindowRebuilder {
                rebuild(rect.width)
                node._lastLaidOutSize = Size(width: rect.width, height: rect.height)
            }
            for child in node.children {
                measureAndPlace(graph: child, in: rect)
            }
        }
    }

    // MARK: - Layout primitives (Layer 2: ZStack only)

    /// Place a layout container's children in `rect`.
    ///
    /// **Layer 2** (here): ZStack — each child placed by `stacked`.
    ///
    /// **Layer 3** (still in `GraphRenderer.renderLayout`): VStack,
    /// HStack, ScrollView. Layout falls back to "recurse with same
    /// rect" for those, then render does its own per-child rect math.
    /// When Layer 3 ships, the per-child rects produced by render
    /// will be moved here, and `GraphRenderer.renderLayout` will
    /// become a pure walk that reads pre-stamped child rects.
    private static func placeLayout(_ node: AttributeNode, info: LayoutInfo, in rect: Rect) {
        switch info.kind {
        case .zstack:
            // Last child wins on overlapping cells; each is placed by
            // `stacked`, and the render walk reads the rects it stamps. A
            // ForEach's rows are the stack's children, as the render walk
            // draws them: placed as one, every row took the union of all of
            // them. The ForEach itself holds the stack, so the pointer
            // still reaches its rows through it.
            stampStructural(node.children, with: rect)
            for child in GraphRenderer.effectiveChildren(of: node) {
                measureAndPlace(graph: child, in: stacked(child, in: rect, alignment: info.alignment))
            }

        case .vstack, .hstack, .scroll:
            // Layer 3 — render still owns child rect computation for
            // these. Recurse with the parent's rect so any descendant
            // GR / modifier still fires its layout-phase contract;
            // render will overwrite the child rects when its own walk
            // distributes flex.
            for child in node.children {
                measureAndPlace(graph: child, in: rect)
            }

        case .split(let axis):
            // SplitView is Layer-2 native: ratios are first-class, so
            // layout owns child rect arithmetic end-to-end (renderer
            // becomes a pure walk). Distribute width/height across
            // children by node.splitRatios, accounting for one
            // divider cell per sibling boundary.
            placeSplit(node, axis: axis, in: rect)
        }
    }

    /// Where a ZStack places `child` in its `rect`: at the size it claims
    /// when offered the stack's, as SwiftUI's does, under every alignment. A
    /// size the child states is its size; on an axis it states nothing about
    /// it takes all of one it claims, and its measured size on one it does
    /// not. Stamped with the whole stack instead, as `.topLeading` once did,
    /// a label on top held the pointer everywhere in the stack, nothing under
    /// it could be hovered or clicked, and its padded rows blanked the layers
    /// beside it. Measured on an axis it claims, a GeometryReader saw one row
    /// and a Divider shrank to a single dash. An `.overlay` or
    /// `.backgroundView` is placed against its base by the same rule, in
    /// `layered`.
    static func stacked(_ child: AttributeNode, in rect: Rect, alignment: Alignment) -> Rect {
        let width = min(rect.width, GraphRenderer.declaredWidth(of: child)
            ?? (GraphRenderer.claimsOffered(child, horizontal: true)
                ? rect.width : GraphMeasurer.measureWidth(child)))
        let height = min(rect.height, GraphRenderer.declaredHeight(of: child)
            ?? (GraphRenderer.claimsOffered(child, horizontal: false)
                ? rect.height : GraphMeasurer.measureHeight(child, proposedWidth: max(1, width))))
        return Rect(
            x: rect.x + alignment.horizontal.offset(for: width, in: rect.width),
            y: rect.y + alignment.vertical.offset(for: height, in: rect.height),
            width: max(1, width), height: max(1, height)
        )
    }

    /// Where an `.overlay`'s or `.backgroundView`'s content sits against its
    /// `base`, which was placed in `rect`: offered the base's frame and
    /// placed in it by `stacked`.
    /// The frame is the base view's own, not the rect the parent happened to
    /// hand down: a stack gives its children the full cross axis, so aligning
    /// against that would pin a badge to the screen edge rather than to the
    /// thing it belongs to. Under `.topLeading` the frame is `rect` itself,
    /// as it was before any other alignment placed: the base is not
    /// measured, and content that claims what it is offered takes `rect`.
    static func layered(_ content: AttributeNode, over base: AttributeNode,
                        in rect: Rect, alignment: Alignment) -> Rect {
        var frame = rect
        if alignment != .topLeading {
            // A base that takes what it is offered — a reader, a frame
            // reaching for `.infinity` — is as big as the rect on that axis,
            // not as its measure, which for a GeometryReader is nothing.
            let baseWidth = GraphRenderer.takesOfferedWidth(base)
                ? rect.width : min(rect.width, GraphMeasurer.measureWidth(base))
            let baseHeight = GraphRenderer.takesOfferedHeight(base)
                ? rect.height
                : min(rect.height, GraphMeasurer.measureHeight(base, proposedWidth: max(1, baseWidth)))
            frame = Rect(x: rect.x, y: rect.y,
                         width: max(1, baseWidth), height: max(1, baseHeight))
        }
        return stacked(content, in: frame, alignment: alignment)
    }

    /// Give `node` and everything under it an empty rect at `rect`'s
    /// corner: a subtree that takes up room and is not drawn in it.
    private static func collapse(_ node: AttributeNode, at rect: Rect) {
        node.rect = Rect(x: rect.x, y: rect.y, width: 0, height: 0)
        for child in node.children {
            collapse(child, at: rect)
        }
    }

    /// Give every structural node among `nodes`, and those nested in them,
    /// the rect of the container they are transparent to.
    private static func stampStructural(_ nodes: [AttributeNode], with rect: Rect) {
        for node in nodes where GraphRenderer.isStructuralLayout(node) {
            node.rect = rect
            stampStructural(node.children, with: rect)
        }
    }

    /// The column — or, for a `.vertical` split, the row — of each divider
    /// between `panes`: the one-cell gap `placeSplit` leaves after each pane
    /// but the last. Where the renderer draws them and a press finds them.
    static func splitDividers(of panes: [Rect], axis: SplitAxis) -> [Int] {
        panes.dropLast().map { axis == .horizontal ? $0.x + $0.width : $0.y + $0.height }
    }

    /// Ratios `placeSplit` lays children out at exactly `sizes` with: what
    /// a divider dragged to a cell writes back. Each non-last child takes
    /// the ceiling of its share, so a ratio of exactly `size / available`
    /// may land a cell long when its product rounds up past the integer —
    /// 20 / 29 × 29 is 20.000000000000004. A share a hair under the size
    /// keeps the ceiling on it.
    static func splitRatios(placing sizes: [Int]) -> [Double] {
        let available = Double(sizes.reduce(0, +))
        guard available > 0 else { return sizes.map { _ in 1 } }
        return sizes.enumerated().map { index, size in
            let share = Double(size) / available
            return index == sizes.count - 1 ? share : share - 1e-9
        }
    }

    /// Lay each split child out in its pane.
    private static func placeSplit(_ node: AttributeNode, axis: SplitAxis, in rect: Rect) {
        for (child, pane) in zip(node.children, splitPanes(of: node, axis: axis, in: rect)) {
            measureAndPlace(graph: child, in: pane)
        }
    }

    /// Distribute `rect` across split children along `axis`, weighted
    /// by `node.splitRatios`. Reserves one cell per sibling boundary
    /// for the divider; the remainder goes to children.
    ///
    /// Rounding rule lives in the inner per-child loop — declared
    /// ratios are honoured to the cell with the trailing child
    /// absorbing rounding error. See the comment block on the loop
    /// for why this beats `round` or Hamilton apportionment.
    ///
    /// Where the dividers are drawn and pressed is asked of the split
    /// itself, never read back off the panes, whose own rects follow what
    /// they draw: a pane moved by `.offset` would carry its divider along.
    static func splitPanes(of node: AttributeNode, axis: SplitAxis, in rect: Rect) -> [Rect] {
        let n = node.children.count
        guard n > 0 else { return [] }
        if n == 1 { return [rect] }

        // Normalize ratios — the public API allows any non-negative
        // doubles; we treat them as proportional weights. Empty or
        // all-zero arrays fall back to uniform distribution so a
        // misconfigured caller still renders cleanly.
        let rawRatios = node.splitRatios.count == n ? node.splitRatios : Array(repeating: 1.0, count: n)
        let total = rawRatios.reduce(0, +)
        let weights: [Double] = total > 0
            ? rawRatios.map { $0 / total }
            : Array(repeating: 1.0 / Double(n), count: n)

        let dividers = n - 1
        let totalLength: Int
        let crossLength: Int
        switch axis {
        case .horizontal:
            totalLength = rect.width
            crossLength = rect.height
        case .vertical:
            totalLength = rect.height
            crossLength = rect.width
        }
        let availableForChildren = max(0, totalLength - dividers)

        // Per-child distribution rule:
        //
        // Non-last children take `ceil(weight × availableForChildren)`.
        // The last child absorbs the remainder so children + dividers
        // sum to `totalLength` exactly.
        //
        // Why ceil-and-trail rather than round-and-trail:
        //
        // 1. Stable visual share. Declaring `[0.6, 0.4]` of a 100-cell
        //    rect produces `[60, 39]` (with 1-cell divider) — the
        //    declared 60% pane is visibly 60 cells, not 59 because of
        //    a `round(0.6 × 99)=59` rounding-down accident. Ratios are
        //    a statement of intent; the first-listed child is the
        //    "anchor" pane and gets at least its declared share.
        //
        // 2. Trailing-error placement is consistent. The last child
        //    always carries any accumulated remainder, matching
        //    i3wm's con_resize behaviour where the last sibling mops
        //    up cell drift. No leftover drifts into a middle pane.
        //
        // 3. No starvation. The clamp in the inner branch caps each
        //    child's size at `available - assigned - dividersAfter`
        //    so a misconfigured ratio set (e.g. `[10, 0.1]` against
        //    20 cells) can't push the last pane below zero.
        var sizes: [Int] = []
        sizes.reserveCapacity(n)
        var assigned = 0
        for (i, weight) in weights.enumerated() {
            let dividersAfter = n - 1 - i
            if i == n - 1 {
                sizes.append(availableForChildren - assigned)
            } else {
                let exact = Double(availableForChildren) * weight
                // ceil(): for non-negative reals, this is "round up
                // unless already an integer". `Int(exact)` floors;
                // adding 1 only when there's a fractional part gives
                // ceil without importing Foundation.
                let floored = Int(exact)
                let size = (Double(floored) == exact) ? floored : floored + 1
                let maxAllowed = max(0, availableForChildren - assigned - dividersAfter)
                let clamped = min(size, maxAllowed)
                sizes.append(clamped)
                assigned += clamped
            }
        }

        var cursor = axis == .horizontal ? rect.x : rect.y
        return sizes.map { size in
            defer { cursor += size + 1 }  // the pane, then its divider cell
            return axis == .horizontal
                ? Rect(x: cursor, y: rect.y, width: size, height: crossLength)
                : Rect(x: rect.x, y: cursor, width: crossLength, height: size)
        }
    }

    // MARK: - Modifier primitives (Layer 2: padding / border / frame)

    /// Place a modifier node's child in `rect`, applying any modifier-
    /// specific rect transform before recursing.
    ///
    /// **Layer 2** (here): padding (inset by amount), border (inset
    /// by 1), frame (clamp dimensions), offset (moved, the node itself
    /// keeping its slot). These are pure rect arithmetic;
    /// they don't depend on env, sibling sizes, or content
    /// measurement. An overlay's or background's content is placed
    /// against its base by `layered`, which render reads too.
    ///
    /// **Layer 3** (still in `GraphRenderer.renderModifier`): modal,
    /// whose centering depends on content measurement. Move with the
    /// rest of Layer 3.
    ///
    /// **Pass-through modifiers** (no rect transform): foreground,
    /// background, bold, italic, underline, flexible, explicitID,
    /// focusable, focusScope, onKeyPress, onAppear, onChange,
    /// onDisappear, onClick, onHover, onPaste, actions, environment.
    /// Child inherits the parent rect unchanged.
    private static func placeModifier(_ node: AttributeNode, effect: ModifierEffect, in rect: Rect) {
        guard let child = node.children.first else { return }
        var childRect = transformedRect(for: effect, parentRect: rect)
        childRect.width -= inspectorColumn(of: node, outerWidth: childRect.width)
        childRect = aligned(childRect, of: child, for: effect)
        childRect = idealSized(childRect, of: child, for: node.carriedEffect)
        if case .offset(let x, let y) = node.carriedEffect {
            childRect.x += x
            childRect.y += y
        }
        measureAndPlace(graph: child, in: childRect)

        // Overlay / backgroundView / modal carry a SECOND child
        // (`children[1]`). An overlay's or background's is placed where
        // render draws it, by the one rule both read. A modal's is stamped
        // with the parent rect as a safe pre-stamp: it is composited over
        // the screen once the tree is drawn, and placed again there.
        if node.children.count > 1 {
            let second = node.children[1]
            switch effect {
            case .overlay(let alignment), .backgroundView(let alignment):
                measureAndPlace(graph: second,
                                in: layered(second, over: child, in: rect, alignment: alignment))
            default:
                measureAndPlace(graph: second, in: rect)
            }
        }
    }

    /// Place the content inside a frame that is bigger than it is.
    ///
    /// A `.frame` states a size; alignment states where the content sits in
    /// it. Without this the content simply drew from the top-left corner and
    /// `.frame(width: 20, alignment: .center)` said nothing. Only a
    /// non-default alignment measures — a frame under `.topLeading` hands its
    /// child the whole rect exactly as before, which is what keeps every view
    /// already written against a frame rendering unchanged.
    private static func aligned(_ rect: Rect, of child: AttributeNode,
                                for effect: ModifierEffect) -> Rect {
        guard case .frame(_, _, _, _, _, _, let alignment) = effect,
              alignment != .topLeading else { return rect }

        // A child that takes the width it is offered takes the frame's, as
        // in SwiftUI, where a frame proposes its size: placed at its natural
        // width instead, a row's Spacer had nothing to grow into.
        let width = GraphRenderer.takesOfferedWidth(child)
            ? rect.width
            : min(rect.width, GraphMeasurer.measureWidth(child))
        let height = min(rect.height,
                         GraphMeasurer.measureHeight(child, proposedWidth: max(1, width)))
        return Rect(
            x: rect.x + alignment.horizontal.offset(for: width, in: rect.width),
            y: rect.y + alignment.vertical.offset(for: height, in: rect.height),
            width: max(1, width), height: max(1, height)
        )
    }

    /// The content of a `.fixedSize` at its ideal size on each fixed axis,
    /// from the corner of `rect`, whether that is bigger or smaller than
    /// `rect`: the size the measurer reports for it, so a container that
    /// made room for it made room for this.
    private static func idealSized(_ rect: Rect, of child: AttributeNode,
                                   for effect: CarriedEffect?) -> Rect {
        guard case .fixedSize(let horizontal, let vertical) = effect else { return rect }
        var sized = rect
        if horizontal { sized.width = GraphMeasurer.measureWidth(child) }
        if vertical { sized.height = GraphMeasurer.measureHeight(child, proposedWidth: max(1, sized.width)) }
        return sized
    }

    /// Compute the child rect for a modifier effect.
    ///
    /// SW-TYPE-ENUM-STATE: explicit switch over `ModifierEffect` so
    /// adding a new effect produces a compile error here, not a
    /// silent layout regression.
    /// The width a modifier lays its child out at, given its own — the rule
    /// `transformedRect` applies, so measurement asks a child about the width
    /// layout will actually hand it. Width never depends on height here.
    static func childWidth(for effect: ModifierEffect, outerWidth: Int) -> Int {
        childRect(for: effect, outerWidth: outerWidth).width
    }

    /// Where a modifier places its child in a parent at the origin
    /// `outerWidth` wide: the child's inset from the parent's leading and
    /// top edges, and its width.
    static func childRect(for effect: ModifierEffect, outerWidth: Int) -> Rect {
        transformedRect(for: effect, parentRect: Rect(x: 0, y: 0, width: outerWidth, height: 0))
    }

    /// The columns a presented inspector takes off the trailing edge of the
    /// view it was declared on — as SwiftUI's does, the view beside it is
    /// laid out narrower rather than drawn over. Measuring, layout, the
    /// render walk and the panel's drawing all ask here, so none of them
    /// can disagree about where the panel is.
    static func inspectorColumn(of node: AttributeNode, outerWidth: Int) -> Int {
        guard let panel = node.inspectorPanel, outerWidth > 0 else { return 0 }
        return min(GraphRenderer.measureWidth(panel), outerWidth)
    }

    private static func transformedRect(for effect: ModifierEffect, parentRect rect: Rect) -> Rect {
        switch effect {
        case .padding(let insets):
            return Rect(x: rect.x + insets.leading,
                        y: rect.y + insets.top,
                        width: max(0, rect.width - insets.horizontal),
                        height: max(0, rect.height - insets.vertical))

        case .border(_, _, let edges):
            // Each drawn edge occupies one cell of the outer rect, so the
            // child shrinks only on the sides that are actually drawn — a
            // leading-only rail costs one column and no rows. Style-agnostic:
            // every BorderStyle draws a 1-cell line.
            return Rect(
                x: rect.x + (edges.contains(.leading) ? 1 : 0),
                y: rect.y + (edges.contains(.top) ? 1 : 0),
                width: max(0, rect.width - edges.horizontalInset),
                height: max(0, rect.height - edges.verticalInset))

        case .frame(let width, let height, let minWidth, let maxWidth, let minHeight, let maxHeight, _):
            var clamped = rect
            if let w = width { clamped.width = min(w, clamped.width) }
            // .infinity skips the min() clamp — the rect already
            // carries the proposed width from the parent stack's flex
            // distribution. Only finite caps narrow the rect further.
            if let maxW = maxWidth?.fixedValue { clamped.width = min(maxW, clamped.width) }
            if let minW = minWidth?.fixedValue { clamped.width = max(minW, clamped.width) }
            if let h = height { clamped.height = min(h, clamped.height) }
            if let maxH = maxHeight?.fixedValue { clamped.height = min(maxH, clamped.height) }
            if let minH = minHeight?.fixedValue { clamped.height = max(minH, clamped.height) }
            return clamped

        case .foreground, .background, .bold, .italic, .underline,
             .flexible, .explicitID,
             .focusable, .focusScope, .prefersDefaultFocus,
             .onKeyPress, .onAppear, .onChange, .onDisappear,
             .onClick, .onHover, .onPaste,
             .actions, .environment, .task,
             .overlay, .backgroundView, .modal:
            // Pass-through modifiers, and those whose base takes the
            // whole rect: the second child an overlay, background or
            // modal carries is placed apart from it.
            return rect
        }
    }
}
