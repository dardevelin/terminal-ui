/// Keyboard-scroll opt-in for `ScrollView`.
///
/// Applied as `ScrollView { ... }.scrollable()`, the modifier turns the
/// scroll view into a focusable widget whose arrow, PageUp / PageDown,
/// Home / End keys adjust the scroll offset directly. This is the missing
/// affordance when a ScrollView's content has no interactive descendants
/// — Tab would otherwise have nowhere to land and the user couldn't see
/// anything past the initial viewport.
///
/// Intentionally NOT the default: a sidebar ScrollView that already
/// forwards arrow presses to a sibling selection handler would fight with
/// the implicit focusable, as it did when this behaviour shipped as an
/// auto-detect in an earlier attempt (reverted). `.scrollable()` makes the
/// intent explicit at the call site.
///
/// The modifier wraps the scroll view in:
/// - `.focusable()` so Tab reaches it
/// - An `.onKeyPress` that mutates the scroll-layout node's `scrollOffset`
///   via a closure registered at graph-build time. The closure walks the
///   view hierarchy at press time to find the nearest enclosing scroll
///   layout node — the `ScrollView` directly beneath the modifier.
extension ScrollView {
    /// Make this scroll view keyboard-scrollable. Users press Tab to focus
    /// the view, then arrows / PageUp / PageDown / Home / End to drive the
    /// offset. The content itself doesn't need any focusable descendants.
    public func scrollable() -> some TerminalView {
        ScrollableScrollView(content: self)
    }
}

/// Internal wrapper that the framework can identify via `_GraphScrollable`
/// so graph construction hooks a scroll-axis-aware key handler on the
/// produced focusable node.
public struct ScrollableScrollView<Content: TerminalView>: TerminalView {
    /// The wrapped scroll view whose offset the key handler drives.
    public let content: ScrollView<Content>

    @_documentation(visibility: internal)
    public var body: some TerminalView {
        content
            .focusable()
            .onKeyPress { [content] event in
                handleScrollKey(event, axis: content.axes)
            }
    }
}

/// Central dispatch: map an arrow / page / home-end press to a scroll
/// delta along the modifier-supplied axis. The actual offset mutation
/// targets the nearest enclosing scroll layout on the graph via the
/// focus engine's current-node. We read rect size from the enclosed
/// node's cached rect — render sets it each frame, so by the time a
/// key arrives we already have the viewport geometry.
private func handleScrollKey(_ event: KeyEvent, axis: ScrollAxis) -> KeyEventResult {
    guard !event.isModifiedNavigation else { return .ignored }
    guard let engine = GraphContext.currentFocusEngine else { return .ignored }
    // Prefer the routing-target node (set by FocusEngine.routeKeyEvent
    // during dispatch) over keyboardFocusID. Wheel events route to the
    // focusable under the cursor, NOT the keyboard-focused element —
    // reading keyboardFocusID here would resolve the wrong subtree
    // when the user wheels over a scrollable while keyboard focus is
    // elsewhere. Falls back to keyboardFocusID for direct keypresses
    // (Tab-to-focus then arrow), which preserves the legacy path.
    let ownerID = GraphContext.currentRoutingNodeID ?? engine.keyboardFocusID
    guard let ownerID,
          let root = engine.lastIndexedRoot,
          let owner = engine.findNode(id: ownerID, in: root),
          let scrollNode = findEnclosedScrollNode(owner) else { return .ignored }
    return _ScrollMath.mutateOffset(event: event, axis: axis, node: scrollNode)
}

private func findEnclosedScrollNode(_ node: AttributeNode) -> AttributeNode? {
    if case .layout(let info) = node.kind, case .scroll = info.kind { return node }
    for child in node.children {
        if let found = findEnclosedScrollNode(child) { return found }
    }
    return nil
}

/// Scroll-offset math shared by `.scrollable()` (focusable + onKeyPress
/// path) and the runtime's wheel-on-bare-ScrollView fallback
/// (`FocusEngine.dispatchWheelToScrollNode`). Both paths must agree on
/// axis-respecting step sizes, page extents, and max-offset clamping
/// so wheel feel is identical regardless of routing.
public enum _ScrollMath {
    /// Move the viewport to `fraction` of the way through the content — what
    /// a press on the scrollbar track means. The inverse of the placement
    /// `scrollbarThumb` computes, so pressing where the thumb is leaves it
    /// where it is.
    ///
    /// `axis` names the bar pressed: on a scroll view that scrolls both
    /// ways, `.horizontal` moves it across and anything else moves it down.
    public static func jump(toFraction fraction: Double, axis: ScrollAxis, node: AttributeNode) {
        guard node.children.first != nil else { return }
        let moved = primary(of: axis)
        let maxOffset = maxOffset(of: node, along: moved)
        let target = (Double(maxOffset) * max(0, min(1, fraction))).rounded()
        node.scrollOffsets[moved] = max(0, min(maxOffset, Int(target)))
    }

    /// The axis paging and Home/End move: down, unless the view scrolls
    /// only across.
    private static func primary(of axes: ScrollAxis) -> Axis {
        axes.contains(.vertical) || !axes.contains(.horizontal) ? .vertical : .horizontal
    }

    /// The cells the content shows through along `axis`: the viewport, less
    /// a bar's row or column on a view that scrolls both ways.
    private static func viewportExtent(of node: AttributeNode, along axis: Axis) -> Int {
        if let visible = node.scrollLayout?.visible,
           node.scrollLayout?.viewport == Size(width: node.rect.width, height: node.rect.height) {
            return axis == .vertical ? visible.height : visible.width
        }
        return axis == .vertical ? node.rect.height : node.rect.width
    }

    private static func maxOffset(of node: AttributeNode, along axis: Axis) -> Int {
        max(0, contentExtent(of: node, along: axis) - viewportExtent(of: node, along: axis))
    }

    /// How far the content reaches along `axis`.
    ///
    /// The render stamps what it actually drew; the measurement is the
    /// fallback for the first frame, before there is a stamp. They differ
    /// whenever content is padded out by a fixed frame or a trailing spacer,
    /// and the drawn extent is the honest one — scrolling into rows that draw
    /// nothing is scrolling into nothing.
    private static func contentExtent(of node: AttributeNode, along axis: Axis) -> Int {
        if let drawn = node.scrollDrawnExtents[axis] { return drawn }
        let environment = GraphRenderer.scrollEnvironment(of: node)
        let fallback = Size(width: node.rect.width, height: node.rect.height)
        return ScrollContent(of: node, environment: environment, fallback: fallback)?.total(axis) ?? 0
    }

    /// Move `node`'s offset for a key: an arrow along its own axis, when
    /// the view scrolls that way; PageUp/PageDown and Home/End along the
    /// primary axis — down, unless the view scrolls only across.
    @discardableResult
    public static func mutateOffset(event: KeyEvent, axis: ScrollAxis, node: AttributeNode) -> KeyEventResult {
        guard node.children.first != nil else { return .ignored }
        let moved: Axis
        let delta: Int
        switch event.key {
        case .up, .down:
            guard axis.contains(.vertical) else { return .ignored }
            moved = .vertical
            delta = event.key == .up ? -1 : 1
        case .left, .right:
            guard axis.contains(.horizontal) else { return .ignored }
            moved = .horizontal
            delta = event.key == .left ? -1 : 1
        case .pageUp, .pageDown, .home, .end:
            moved = primary(of: axis)
            let pageStep = max(1, viewportExtent(of: node, along: moved) - 1)
            switch event.key {
            case .home: node.scrollOffsets[moved] = 0; return .handled
            case .end: node.scrollOffsets[moved] = maxOffset(of: node, along: moved); return .handled
            default: delta = event.key == .pageUp ? -pageStep : pageStep
            }
        default:
            return .ignored
        }
        let maxOffset = maxOffset(of: node, along: moved)
        node.scrollOffsets[moved] = max(0, min(maxOffset, node.scrollOffsets[moved] + delta))
        return .handled
    }
}
