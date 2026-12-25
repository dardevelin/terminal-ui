import Foundation

/// Base class for all nodes in the attribute graph.
/// Persistent across frames — created once, updated in place.
///
/// Marked `@unchecked Sendable` so it can be carried by `@TaskLocal`
/// `GraphContext.currentNode`. A node belongs to its graph's thread — the
/// main actor for the runtime's graph, the caller's for `TerminalApp.print`
/// — and its mutable state is not safe to touch from any other. A change to
/// observed state on another thread reaches it only through the graph's
/// `InvalidationInbox`.
public class AttributeNode: @unchecked Sendable {
    /// Structural identity — stable across frames, the reconciler's match key.
    public let id: NodeID
    /// What this node is — primitive, layout, modifier, or composite body.
    /// The render and measure walks switch on it; nothing casts.
    public var kind: NodeKind {
        didSet { keptTextLayouts = nil }
    }
    /// The layouts of the text this node draws, until ``kind`` is set.
    private var keptTextLayouts: TextLayouts?
    /// Owning node; weak to break the cycle with ``children``. Nil at the root.
    public weak var parent: AttributeNode?
    /// Child nodes in declaration order.
    public var children: [AttributeNode] = []
    /// Whether this node needs re-evaluation on the next update. New nodes
    /// start dirty; ``markDirty()`` sets it, reconciliation clears it.
    public var isDirty: Bool = true

    /// Cached layout result — the rectangle this node occupies
    public var rect: Rect = Rect(x: 0, y: 0, width: 0, height: 0)

    /// Style inherited from parent + modifiers
    public var resolvedStyle: Style = .plain

    /// State storage slots — persisted across body re-evaluations.
    /// @TerminalState creates slots here during first body evaluation.
    /// Dictionary keyed by source location for O(1) lookup.
    public var stateSlots: [String: any AnyStateStorage] = [:]

    /// Cached intrinsic width — nil means needs recomputation.
    /// Invalidated when markDirty() is called (content changed).
    public var cachedWidth: Int?

    /// Cached intrinsic height — nil means needs recomputation.
    public var cachedHeight: Int?
    /// Proposed width the `cachedHeight` was computed at. Height is
    /// width-dependent whenever wrapping is involved, so the measurer must
    /// recompute when the width changes.
    public var cachedHeightWidth: Int?

    /// Whether this node can receive focus (set by .focusable() modifier).
    public var isFocusable: Bool = false
    /// Whether this node's `.foreground` gives way to one stated above it;
    /// see `ForegroundModifier.yieldsToStated`.
    var foregroundYieldsToStated = false
    /// Where this node's presented content is drawn, when it is a modal.
    var presentationPlacement = PresentationPlacement.centered
    /// Closes this node's presentation, when it is a menu: see
    /// `GraphModifier.dismissal`.
    var presentationDismissal: (() -> Void)?
    /// What this modifier node does to its content, when the public effects
    /// have no case for it; see ``CarriedEffect``.
    var carriedEffect: CarriedEffect?

    /// Takes a modifier's effect and what rides with it.
    func apply(_ modifier: GraphModifier) {
        kind = .modifier(modifier.effect)
        foregroundYieldsToStated = modifier.foregroundYieldsToStated
        presentationPlacement = modifier.placement
        presentationDismissal = modifier.dismissal
        carriedEffect = modifier.carriedEffect
    }

    /// Whether a `.disabled()` above switches this node off. Read from the
    /// tree by `FocusEngine.rebuildIndex`, as the three below are.
    var isDisabled = false
    /// Whether focus was on this node when it was disabled. It stays there
    /// until the user moves it: a button that disables itself while it works
    /// would otherwise send the next Enter to whatever comes after it.
    var holdsDisabledFocus = false
    /// Whether focus here is a reading position; see `isReadOnlyFocus`.
    var isReadOnly = false
    /// Identifier of the nearest `.focusScope(id)` around this focusable, or
    /// nil outside one. FocusEngine clamps directional navigation to it:
    /// arrows stay within a scope, Tab still crosses scopes.
    public var scopeID: String?

    /// How many presented modals enclose this node: 0 outside any modal,
    /// 1 inside one, 2 inside a modal presented from within a modal.
    ///
    /// Distinct from `scopeID`: a scope GROUPS focusables so arrows stay
    /// local while Tab deliberately crosses it, whereas containment TRAPS
    /// Tab entirely. This is the terminal expression of the platform
    /// modality rule — a modal presentation "prevents interaction with the
    /// parent view and requires an explicit action to dismiss" (Apple HIG,
    /// Patterns → Modality). A panel that dims the background but lets Tab
    /// walk behind it is not modal.
    ///
    /// Read from the tree, so it is right the moment a node is linked, even
    /// one a reader rebuilt during layout. Which presentation contains focus
    /// is decided by `Presentations`, the order they are drawn in.
    public var containmentDepth: Int {
        var depth = 0
        var node = self
        while let parent = node.parent {
            if parent.presentedContent === node { depth += 1 }
            node = parent
        }
        return depth
    }

    /// Whether onAppear has already fired for this node.
    public var didAppear: Bool = false

    /// Last observed value seen by an `.onChange(of:)` modifier on this node.
    /// Stored as `Any` because the `ModifierEffect` enum is generic-free; the
    /// modifier carries its own `Equatable` comparator that decides whether a
    /// stored-vs-current pair represents a change. Nil before the first probe.
    public var lastObservedValue: Any?

    /// Closure to invoke when this node is detached from the tree. Set by
    /// `_RemovalLifecycleModifier.captureDisappear` during construct/update;
    /// invoked from `AttributeGraph` whenever a node leaves the tree (layout
    /// rebuild, conditional flip, etc.). Nil for nodes without onDisappear.
    public var onDisappearAction: (() -> Void)?

    /// Async work owned by this node, started by `.task { }` when the node
    /// first appears and cancelled when it leaves the tree.
    ///
    /// The handle lives here rather than in the modifier because `body`
    /// rebuilds the modifier — and its closure — every frame: a handle held by
    /// the modifier would be a different one by the time anything came to
    /// cancel it, and the work would outlive the view that started it.
    public var lifecycleTask: Task<Void, Never>?

    /// The `.task(id:)` value this node's running task was started for. A new
    /// value cancels the old task and starts a fresh one; nil when the task
    /// carries no identity and so runs once for the node's lifetime.
    public var lifecycleTaskID: AnyHashable?

    /// Set when the node leaves the tree, by the walk that runs its
    /// `onDisappear`. Its `parent` is weak and outlives the removal while the
    /// old parent stays in the tree, so it cannot tell a dropped node from an
    /// attached one: an invalidation still pending would run the body again
    /// and restart its task.
    var isRetired = false

    /// Last `EquatableTerminalView` value cached for the user-Equatable
    /// fast path in `updateNode`. Stored as `Any` so the type-erased
    /// reconciler can compare new vs cached without naming the generic
    /// content type. Nil before the first build of a composite.
    public var lastEquatableInput: Any?

    /// Last raw view value cached for the Mirror-based reflective
    /// compare in `updateNode`. Stored for every composite — when a
    /// fresh value arrives and `Mirror`-walking it field-by-field shows
    /// equality with this cache, `evaluateBody` can be skipped exactly
    /// like the Equatable wrapper path. Closures and incomparable
    /// reference types defeat the compare (the documented parity
    /// ceiling — see `AttributeGraph.reflectiveEqual`). Nil before the
    /// first `updateNode` for this composite.
    public var lastInputView: Any?

    /// Closure that re-runs this node's body with the cached view value.
    /// Captured by `evaluateBody` / `constructComposite` where the
    /// generic view type `V` is still in scope; invoked by
    /// `AttributeGraph.drain()` to re-evaluate dirty nodes in place
    /// without reflecting over `V`. Nil for non-composite nodes.
    public var bodyReplay: ((AttributeGraph, AttributeNode) -> Void)?

    /// EnvironmentValues snapshot captured during the render walk. The
    /// renderer writes the in-flight `GraphContext.currentEnvironment`
    /// here at every node it visits, so handlers and tooling can read
    /// per-subtree resolved env between events without a replay walk.
    /// SwiftUI's `@Environment` reads target the same kind of cache;
    /// matching the shape unlocks future preview tooling that asks
    /// "what does this node see?" without re-running the world.
    /// Underscored: framework-internal access pending a deliberate
    /// public preview API. Cleared on `markDirty` so a stale env
    /// value cannot survive an env-modifier change.
    public var _resolvedEnv: EnvironmentValues?

    /// The environment values this node's body read the last time it ran,
    /// and what each was, recorded by `@TerminalEnvironment` as it is read.
    /// A change to a value that is not in here cannot change what the body
    /// produces, so it need not run again — this is what lets a focus change
    /// re-run only the bodies that asked whether they are focused, and a
    /// theme switch re-run only the bodies that drew with the theme.
    /// Each entry answers whether an environment still holds the value read.
    var environmentReads: [AnyKeyPath: (EnvironmentValues) -> Bool] = [:]

    /// Whether any value this body read is different in `environment`.
    func environmentReadsDiffer(from environment: EnvironmentValues) -> Bool {
        environmentReads.values.contains { holdsValueRead in !holdsValueRead(environment) }
    }

    /// Focus granularity in force where this node was built, or nil when the
    /// author expressed no preference and the container's own shape decides.
    ///
    /// Captured at construction rather than read from `_resolvedEnv`, which is
    /// only written during render: the runtime rebuilds the focus index and
    /// auto-focuses *before* the first frame is drawn, so a render-time read
    /// would silently ignore the author's choice on the frame that picks the
    /// initially focused node.
    public var focusGranularity: FocusGranularity?

    /// Scroll offset for scroll layout nodes along their primary axis — the
    /// vertical one when they scroll both ways — persisted across frames.
    /// Positive values scroll content left (horizontal) or up (vertical).
    public var scrollOffset: Int {
        get { scrollOffsets[primaryScrollAxis] }
        set { scrollOffsets[primaryScrollAxis] = newValue }
    }

    /// Scroll offset along each axis. An axis the node does not scroll
    /// stays at 0.
    var scrollOffsets = PerAxis(0)

    /// The axis `scrollOffset`, `scrollDrawnExtent` and
    /// `scrollAffordanceRect` speak for: vertical, unless the node scrolls
    /// horizontally only.
    var primaryScrollAxis: Axis {
        if case .layout(let info) = kind, case .scroll(let axes) = info.kind,
           !axes.contains(.vertical), axes.contains(.horizontal) {
            return .horizontal
        }
        return .vertical
    }

    /// The offset a `.defaultScrollAnchor(_:)` put this scroll node at on the
    /// last render, per axis, nil before one has. While the offset is still
    /// there, the reader has not scrolled away from the anchor.
    var scrollAnchoredOffsets = PerAxis<Int?>(nil)

    /// For a scroll node under `.scrollPosition(id:anchor:)` with a binding:
    /// the position it last agreed with the app on — the id, and the offsets
    /// that id meant. A bound id that differs is the app moving the view; an
    /// offset that differs is the reader moving it.
    var scrollPositionSeen: (id: AnyHashable?, offsets: PerAxis<Int>)?

    /// For a scroll node under `.onScrollTargetVisibilityChange`: the ids last
    /// reported as seen, so an unchanged set is not reported again.
    var scrollVisibleSeen: [AnyHashable]?

    /// How far the scroll content actually *draws* along its primary axis,
    /// as opposed to how tall it declares itself. Stamped each render, nil
    /// until then.
    ///
    /// Content padded out by a fixed frame or a trailing spacer measures taller
    /// than it draws, and an affordance derived from the measurement promises
    /// content that is not there: a list sitting on its last row still showed
    /// ▼ and still scrolled, into blank space, which reads as a stuck pane
    /// rather than as the end of the list.
    public var scrollDrawnExtent: Int? {
        get { scrollDrawnExtents[primaryScrollAxis] }
        set { scrollDrawnExtents[primaryScrollAxis] = newValue }
    }

    /// How far the scroll content draws along each axis it scrolls.
    var scrollDrawnExtents = PerAxis<Int?>(nil)

    /// How render last laid a scroll node's content out, for the passes that
    /// place the offset before render to measure the same way.
    var scrollLayout: ScrollLayout?

    /// The cells this frame's render painted with the primary axis's
    /// scrollbar and its edge indicators, or nil when the content fits and
    /// nothing was drawn.
    ///
    /// Stamped by the renderer rather than re-derived at click time so the
    /// cells that respond are exactly the cells the user can see. The two
    /// would have to agree on the viewport, the content extent and whether
    /// indicators are visible at all — three chances to drift apart.
    public var scrollAffordanceRect: Rect? {
        get { scrollAffordanceRects[primaryScrollAxis] }
        set { scrollAffordanceRects[primaryScrollAxis] = newValue }
    }

    /// The cells each axis's scrollbar was painted in this frame.
    var scrollAffordanceRects = PerAxis<Rect?>(nil)

    /// `ScrollView(showsIndicators:)`: false hides the bars whatever the
    /// environment says.
    var scrollShowsIndicators = true

    /// Per-child ratios for SplitView (LayoutKind.split). Populated
    /// at graph construction; consumed by Layout.measureAndPlace to
    /// distribute width/height across siblings.
    /// Empty for any non-split layout.
    public var splitRatios: [Double] = []

    /// `ActionScope` attached to this node by the `.actions { ... }`
    /// modifier. The runtime's input dispatcher walks the focus chain
    /// to root collecting scopes and matches input bindings against
    /// the aggregate. Nil for nodes with no `.actions` modifier.
    /// Cleared and re-stamped during the modifier's lifecycle hook so
    /// reconciliation refreshes the bindings cleanly.
    public var _actionScope: ActionScope?

    /// The `.keyboardShortcut` applied here, stamped by its modifier's
    /// lifecycle hook. The dispatcher finds it anywhere in the window, not
    /// only on the focus chain as it finds `_actionScope`.
    var keyboardShortcut: ShortcutStamp?

    /// Input handlers stamped by the `.onKeyPress` / `.onClick` / `.onPaste` /
    /// `.onHover` modifiers, kept on the node rather than only in the
    /// `FocusEngine`'s tables.
    ///
    /// The live run loop clears the engine's handler tables every frame and
    /// re-registers during graph update. A *cached* composite subtree is
    /// skipped by `evaluateBody`, so its handlers would never be re-registered
    /// and the control would go dead. Because the node object persists across a
    /// cached update, storing the handler here lets `FocusEngine.rebuildIndex`
    /// — which walks every node unconditionally — re-register it regardless of
    /// whether the body re-ran. Registration is thus a function of tree shape,
    /// the same principle containment stamping uses.
    public var _keyHandler: ((KeyEvent) -> KeyEventResult)?
    public var _clickHandler: ((Int, Int) -> Void)?
    /// The tap gesture this view waits for.
    var _tapHandler: TapGesture?
    /// What this view does with a bracketed paste, from `.onPaste`.
    var _pasteHandler: ((String) -> Void)?
    /// What this view does as the pointer enters and leaves it, from
    /// `.onHover`.
    var _hoverHandler: ((Bool) -> Void)?
    /// The `@TerminalFocusState` this view reports its focus to, from
    /// `.focused`.
    var _focusStateBinding: (any FocusStateBinding)?

    /// The drag gesture this view follows.
    var _dragHandler: DragGesture?
    /// Rewrites the ratios of the SplitView split this node lays out, in the
    /// `SplitState` it came from: what dragging a divider does.
    var _resizeSplit: (([Double]) -> Void)?

    /// Scrolls this view one wheel step toward the given arrow, and says
    /// whether it moved; see `View.onScrollWheel`.
    var _wheelHandler: ((ScrollWheelEvent) -> Bool)?

    /// Memoised: true iff this node OR any descendant has `.viewBody`
    /// kind. Filled bottom-up at the end of `AttributeGraph.update(from:)`
    /// so `GraphMeasurer.containsViewBody` is O(1) on the measurement
    /// hot path. Nil before the first stamp; the helper falls back to
    /// a lazy descendant walk that fills the cache and returns the
    /// correct answer either way.
    public var _containsViewBody: Bool?

    /// Memoised alongside `_containsViewBody`: true iff this node or a
    /// descendant read the environment, or might without the walk knowing —
    /// a reader's content is rebuilt during layout, after the stamp. Nil
    /// before the first stamp, which counts as true.
    var _readsEnvironmentBelow: Bool?

    /// Memoised alongside `_containsViewBody`: true iff this node or a
    /// descendant hosts a presentation — a `.modal` modifier, which every
    /// presentation is built on — presented or not. Nil for a node built
    /// since the last stamp, which a walk then fills.
    var _holdsPresentationBelow: Bool?

    /// Last `Size` `geometryRebuilder` was invoked at by the layout
    /// phase. Render reads this to confirm the GR's child subtree is
    /// already laid out at the rect's size; if not (the rare case of
    /// a renderer-only call path that bypassed `Layout.measureAndPlace`),
    /// render falls back to firing the rebuilder defensively. The
    /// runtime always calls Layout first so production render is pure.
    public var _lastLaidOutSize: Size?

    /// GeometryReader rebuild hook. When non-nil the renderer invokes this
    /// with the node's actual rect size each frame. The closure rebuilds the
    /// `geom.content(size)` view value and *updates* the existing child
    /// subtree in place — preserving NodeIDs, `@TerminalState` storage,
    /// focus registrations, and lifecycle bookkeeping. The
    /// previous implementation replaced `node.children` wholesale on every
    /// render, which destroyed identity.
    ///
    /// The closure receives the owning node so it can locate the existing
    /// child (`node.children.first`) before deciding whether to update or
    /// rebuild (e.g. on the very first render before any seed exists).
    public var geometryRebuilder: ((Size, AttributeNode) -> Void)?

    /// The canvas this node draws, or nil for any other node.
    ///
    /// A canvas is a `.primitive(.empty)` leaf carrying its renderer here:
    /// it measures to nothing and draws nothing of its own, as `.empty`
    /// does, and the renderer and layout look here for the rest. A case of
    /// its own in the public `PrimitiveContent` would break every switch
    /// over it outside the framework.
    var canvas: Canvas?

    /// The fewest cells a `.primitive(.spacer)` takes along its stack's
    /// axis, or nil for no minimum and for any other node. Kept here rather
    /// than on the case for the reason ``canvas`` is.
    var spacerMinLength: Int?

    /// A canvas's planes, kept from frame to frame so drawing it reuses
    /// their storage; nil for any other node.
    var canvasRaster: CanvasRaster?

    /// The date a `TimelineView` last drew at: what a paused animation keeps
    /// showing. For a `.colorCycle`, when its colours last moved, nil while
    /// they are held. Nil for any other node.
    var timelineDate: Date?

    /// How far through a turn a `.colorCycle`'s colours are, from 0 up to 1.
    var colorCyclePhase = 0.0

    #if DEBUG
    /// What the debug tools call this node: its kind's name, or `Canvas`.
    var debugName: String {
        canvas == nil ? carriedEffect?.name ?? kind.debugName : "Canvas"
    }
    #endif

    /// What a reader node takes from its container, or nil for any other
    /// node. Set alongside ``geometryRebuilder``; the passes read it to decide
    /// whether the reader is told its height or measures it.
    public var readerSizing: ReaderSizing?

    /// The width and graph update a reader's content was last built for —
    /// the memo `WidthReader` rebuilds consult. Cleared when the node is
    /// handed a new closure, which may build other content.
    var _readerBuild: (width: Int, generation: Int)?
    /// What watches the state a reader's closure reads; nil on any other node.
    var readerWatch: ReaderWatch?

    /// A list given a `visibleCount`: rebuilds its rows for the width a pass
    /// lays it out or measures it at. Apart from ``geometryRebuilder`` so the
    /// list is not flexible — it states its height, and is as wide as its
    /// rows — while still measuring its rows at the width it is given.
    var rowWindowRebuilder: ((Int) -> Void)?

    /// The window a list last drew, and the rows its `ForEach` holds for it —
    /// what the next pass measures first — with the graph's `frame` the pass
    /// ran in, nil for the build that seeded the list.
    var _rowWindowBuild: (window: RowWindow, rows: [Int], frame: Int?)?

    /// Set by the list holding this row: nil for a row drawn whole, the
    /// lines a row cut off at the window's foot is drawn in, or 0 for a row
    /// kept but not drawn — the one past the window that stopped its walk.
    ///
    /// That row stays in the tree because the next frame's walk asks about
    /// it again: rebuilt and dropped every frame, it would appear and
    /// disappear every frame. Taking no lines, drawing nothing and holding no
    /// focus, it is as absent as a row that was never built.
    var _rowWindowLines: Int?

    /// Whether this node is a row its list keeps but does not draw.
    var isHeldOutOfWindow: Bool { _rowWindowLines == 0 }

    /// Whether this node is a `.hidden()` view: measured and given its
    /// space, never drawn, and as absent as a held-out row to the pointer
    /// and to focus.
    var isHidden: Bool { carriedEffect == .hidden }

    /// Creates a node, dirty by default so the first update evaluates it,
    /// and snapshots the focus granularity in force at the construction
    /// site — see ``focusGranularity`` for why render-time reads are too late.
    public init(id: NodeID, kind: NodeKind) {
        self.id = id
        self.kind = kind
        // The env-modifier walk binds `currentEnvironment` around the
        // construction of a modifier's children, so this reads the author's
        // preference for the subtree this node is being built into.
        self.focusGranularity = GraphContext.currentEnvironment?.focusGranularity
    }

    /// Every node above this one, root first.
    var ancestors: [AttributeNode] {
        var chain: [AttributeNode] = []
        var current = parent
        while let ancestor = current {
            chain.append(ancestor)
            current = ancestor.parent
        }
        chain.reverse()
        return chain
    }

    /// The children in the order they are drawn, the last on top. That is
    /// `children`, but for a background: its content is the second child
    /// and drawn first, under the base. A pointer walk that took the last
    /// child as topmost gave a background's handlers the cells its view
    /// covers.
    var childrenInDrawOrder: [AttributeNode] {
        if case .modifier(.backgroundView) = kind, children.count == 2 {
            return [children[1], children[0]]
        }
        return children
    }

    /// The parent, unless this node is what a modal presents. A presentation
    /// owns the keyboard as it owns the screen, so a key — or an action's
    /// binding — that its content does not take must not climb out into the
    /// view that declared it: modality "prevents interaction with the parent
    /// view" (Apple HIG, Patterns → Modality).
    var parentWithinPresentation: AttributeNode? {
        guard let parent, parent.presentedContent !== self else { return nil }
        return parent
    }

    /// Whether this node is `subtree` or lies below it.
    func isWithin(_ subtree: AttributeNode) -> Bool {
        var current: AttributeNode? = self
        while let candidate = current {
            if candidate === subtree { return true }
            current = candidate.parent
        }
        return false
    }

    /// The content this node presents over the screen — the second child of
    /// a presented modal — or nil when it presents nothing.
    /// The panel of a presented inspector, which takes a column of this
    /// node's width rather than drawing over the screen.
    var inspectorPanel: AttributeNode? {
        presentationPlacement == .trailing ? presentedContent : nil
    }

    var presentedContent: AttributeNode? {
        guard case .modifier(.modal(let isPresented)) = kind, isPresented,
              children.count > 1 else { return nil }
        return children[1]
    }

    /// How this node's text, `spans`, is laid out in rows at `width`.
    func textRows(_ spans: [TextSpan], width: Int, options: TextRowOptions) -> TextRows {
        if let keptTextLayouts { return keptTextLayouts.rows(width: width, options: options) }
        let layouts = TextLayouts(spans)
        keptTextLayouts = layouts
        return layouts.rows(width: width, options: options)
    }

    /// Mark this node and its layout ancestors as needing re-evaluation.
    /// Also invalidates cached measurements up the tree.
    public func markDirty() {
        isDirty = true
        cachedWidth = nil
        cachedHeight = nil
        cachedHeightWidth = nil
        _resolvedEnv = nil
        parent?.markLayoutDirty()
    }

    /// Writes what this node sets in the environment of the nodes below it:
    /// an environment modifier's values, and — for a focusable node — whether
    /// focus is on it, which is what `isFocused` reads in its content.
    func applyEnvironment(to env: inout EnvironmentValues) {
        switch kind {
        case .modifier(.environment(let apply)): apply(&env)
        case .modifier(.focusable): env.isFocused = env.focusedID == id
        default: break
        }
    }

    /// Whether ``applyEnvironment(to:)`` writes anything.
    var setsEnvironment: Bool {
        switch kind {
        case .modifier(.environment), .modifier(.focusable): true
        default: false
        }
    }

    /// Mark layout dirty up the tree and invalidate measurement caches.
    func markLayoutDirty() {
        cachedWidth = nil
        cachedHeight = nil
        cachedHeightWidth = nil
        if case .layout = kind {
            isDirty = true
        }
        parent?.markLayoutDirty()
    }
}

/// Discriminated node kind — switch on this, never `as?` cast.
public enum NodeKind {
    /// A leaf that draws cells directly; see ``PrimitiveContent``.
    case primitive(PrimitiveContent)
    /// A container that positions children (stack, scroll, split…).
    case layout(LayoutInfo)
    /// A modifier applied to the subtree beneath it.
    case modifier(ModifierEffect)
    /// A user view's evaluated `body` — one node per composite view.
    case viewBody(ViewBodyInfo)

    /// Quick kind checks for reconciliation type-safety.
    var isPrimitive: Bool {
        if case .primitive = self { return true }
        return false
    }

    func isLayout(_ kind: LayoutKind) -> Bool {
        if case .layout(let info) = self { return info.kind == kind }
        return false
    }

    var isModifier: Bool {
        if case .modifier = self { return true }
        return false
    }

    var isViewBody: Bool {
        if case .viewBody = self { return true }
        return false
    }
}

#if DEBUG
extension NodeKind {
    var debugName: String {
        switch self {
        case .primitive(let c):
            switch c {
            case .text: "Text"
            case .spacer: "Spacer"
            case .divider: "Divider"
            case .progressBar: "ProgressBar"
            case .spinner: "Spinner"
            case .empty: "Empty"
            case .cellBuffer: "BufferView"
            }
        case .layout(let info):
            switch info.kind {
            case .vstack: "VStack"
            case .hstack: "HStack"
            case .zstack: "ZStack"
            case .scroll(let axes):
                "ScrollView(\(axes.letters))"
            case .split(let axis):
                axis == .horizontal ? "SplitView(H)" : "SplitView(V)"
            }
        case .modifier(let effect):
            switch effect {
            case .foreground: "fg"
            case .background: "bg"
            case .bold: "bold"
            case .italic: "italic"
            case .underline: "underline"
            case .padding: "padding"
            case .border: "border"
            case .frame: "frame"
            case .flexible: "flexible"
            case .explicitID: "id"
            case .overlay: "overlay"
            case .backgroundView: "bgView"
            case .modal: "modal"
            case .focusable: "focusable"
            case .focusScope: "focusScope"
            case .prefersDefaultFocus: "prefersDefaultFocus"
            case .onKeyPress: "onKeyPress"
            case .onAppear: "onAppear"
            case .onChange: "onChange"
            case .onDisappear: "onDisappear"
            case .task: "task"
            case .onClick: "onClick"
            case .onHover: "onHover"
            case .onPaste: "onPaste"
            case .environment: "environment"
            case .actions: "actions"
            }
        case .viewBody(let info):
            info.viewTypeName
        }
    }
}
#endif

// MARK: - Primitive

/// What a `.primitive` leaf node draws — the closed set of contents the
/// renderer's enum dispatch understands.
public enum PrimitiveContent {
    /// Styled text runs; `\n` in a span starts a new row.
    case text([TextSpan])
    /// Elastic blank space along the enclosing stack's axis.
    case spacer
    /// A one-cell rule across the enclosing stack's cross axis.
    case divider
    /// A determinate progress row: `value` is the completed fraction in
    /// `0...1`, drawn with `filled`/`empty` glyphs.
    case progressBar(value: Double, label: String?, filled: Character, empty: Character)
    /// One animated glyph — frame `frame` of `style`'s cycle.
    case spinner(frame: Int, style: SpinnerStyle)
    /// Renders nothing and occupies no cells.
    case empty
    /// Pre-rasterized cell content. The renderer blits `source[x, y]`
    /// to `buffer[rect.x + x, rect.y + y]` for the intersection of
    /// the source's dimensions and the rect — including `.empty`
    /// source cells, which is the deliberate divergence from the
    /// ScrollView local-buffer pattern.
    case cellBuffer(CellBuffer)
}

// MARK: - Layout

/// Parameters a `.layout` node carries — which container algorithm runs,
/// plus the spacing and alignment the container was declared with.
public struct LayoutInfo {
    /// The container algorithm that positions this node's children.
    public var kind: LayoutKind
    /// Child sizes cached by the most recent measurement pass, in child order.
    public var childSizes: [Size] = []
    /// `true` when the layout node was synthesized by a result builder
    /// (TupleView) or by `ForEach`. Structural vstacks are transparent
    /// to focus navigation and measurement routing — they don't
    /// introduce a new axis the way a user-written `VStack` does. Set
    /// at construction time so the heuristic-based detector (which mis-
    /// classified user VStacks nested inside composite bodies) is
    /// replaced by a hard, reliable flag.
    public var isStructural: Bool = false

    /// Blank cells the stack leaves between children. Zero for structural
    /// stacks — a result builder's grouping is not a place the author asked
    /// for a gap.
    public var spacing: Int = 0

    /// Where a child narrower or shorter than the stack's cross axis sits.
    /// Both stacks and `ZStack` carry the pair; each reads the one it needs.
    public var alignment: Alignment = .topLeading

    /// Creates layout info for a container node; defaults describe an
    /// author-written, unspaced, top-leading-aligned container.
    public init(kind: LayoutKind, isStructural: Bool = false,
                spacing: Int = 0, alignment: Alignment = .topLeading) {
        self.kind = kind
        self.isStructural = isStructural
        self.spacing = spacing
        self.alignment = alignment
    }
}

/// The container algorithm a layout node runs — one case per layout
/// primitive the graph lays out natively.
public enum LayoutKind: Equatable {
    /// Children stacked top-to-bottom.
    case vstack
    /// Children laid side-by-side, left-to-right.
    case hstack
    /// Children overlaid in declaration order, later ones drawn on top.
    case zstack
    /// A viewport over content larger than the assigned rect, offset along
    /// the given axes by the node's persisted scroll offsets.
    case scroll(ScrollAxis)
    /// Resizable split container with explicit per-child ratios.
    /// Children laid side-by-side (`.horizontal`) or stacked
    /// (`.vertical`) with one cell of divider between siblings.
    /// Per-child ratios live on the AttributeNode itself
    /// (`splitRatios`); read by Layout to distribute width/height.
    case split(SplitAxis)
}

/// A two-dimensional extent in terminal cells — the currency of the
/// measurement pass, where every node reports how many columns and rows
/// it wants within the space it was offered.
public struct Size: Equatable, Sendable {
    /// Horizontal extent in cells (columns).
    public var width: Int
    /// Vertical extent in cells (rows).
    public var height: Int

    /// Create a size from cell counts.
    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }

    /// The empty size (0 × 0) — what zero-content views measure to.
    public static let zero = Size(width: 0, height: 0)
}

// MARK: - Modifier

extension Optional where Wrapped == Color {
    /// A background effect's colour as the debug tools print it.
    var groundDescription: String { map { "\($0)" } ?? "inherited" }
}

/// The render/layout-time effect a modifier node applies to its child
/// subtree, carried in ``NodeKind/modifier(_:)``.
///
/// One enum rather than open dispatch keeps the render hot path a switch:
/// `GraphRenderer.renderModifier` gives every case its drawing meaning, and
/// layout consults the geometry-affecting cases (`.padding`, `.border`,
/// `.frame`, `.flexible`) when measuring. Handler-shaped cases carry no
/// payload — the closure lives on the node or on `FocusEngine`, keeping this
/// enum free of generic parameters.
public enum ModifierEffect {
    /// Sets the foreground (text) color for the subtree's styled cells.
    case foreground(Color)
    /// Sets the background color for the subtree's styled cells; `nil`
    /// leaves them on the ground they inherit.
    case background(Color?)
    /// Renders the subtree's text bold.
    case bold
    /// Renders the subtree's text italic.
    case italic
    /// Renders the subtree's text underlined.
    case underline
    /// Insets the child's rect by the given cell count on all four sides;
    /// layout stamps the inset rect, render passes it through unchanged.
    case padding(EdgeInsets)
    /// Draws the requested border edges at the node's outer rect and insets
    /// the child one cell per drawn edge. A nil colour inherits the
    /// surrounding foreground.
    case border(BorderStyle, Color?, BorderEdges)
    /// Clamps the child's rect to the given exact/min/max dimensions and
    /// places smaller content within the frame by `alignment`; `.infinity`
    /// maxima opt the axis into stack flex distribution.
    case frame(width: Int?, height: Int?, minWidth: FrameDimension?, maxWidth: FrameDimension?, minHeight: FrameDimension?, maxHeight: FrameDimension?, alignment: Alignment)
    /// `.flexible(_:grow:)` — opt-in flex distribution along `axes`.
    /// Inside a stack on the matching axis, the renderer treats this
    /// child like a `Spacer` for distribution purposes but renders the
    /// wrapped content into the allocated rect. `grow` weights the
    /// share when multiple flex siblings compete for the remainder.
    case flexible(axes: FrameAxes, grow: Int)
    /// Splices a user-provided identity (`.id(...)`) into the child's node
    /// path so state and focus follow the value, not the position: a child
    /// minted under another value is replaced, not updated. The node itself
    /// stays put, for scroll targeting. No visual effect.
    case explicitID(AnyHashable)
    /// Renders the base, then the second child on top of it, placed by
    /// `alignment` within the base view's own frame.
    case overlay(alignment: Alignment)     // child[0] = base, child[1] = overlay content
    /// Renders the background child first, placed by `alignment` within
    /// the base view's own frame, then the base over it, so the base's
    /// cells win wherever both draw.
    case backgroundView(alignment: Alignment)  // child[0] = base, child[1] = background content (render bg first)
    /// Renders the base always; while presented, defers the panel child to
    /// composite over the full screen after the main walk, trapping focus
    /// inside it (containment).
    case modal(isPresented: Bool) // child[0] = base, child[1] = modal content (when presented)
    /// Marks the child able to receive keyboard focus; the focus indicator
    /// is drawn after the main render pass.
    case focusable   // marks the child as able to receive focus
    /// Groups focusable descendants under one scope id: arrow navigation
    /// stays inside the scope, Tab still crosses it. No visual effect.
    case focusScope(String) // groups focusable descendants; arrows stay within
    /// When true, marks the first focusable in the subtree as the one
    /// focused when nothing is. No visual effect; Tab order is unchanged.
    case prefersDefaultFocus(Bool)
    /// Attaches a key handler that fires while the subtree holds keyboard
    /// focus; render is a pass-through.
    case onKeyPress  // attaches a key handler (handler stored on FocusEngine, not here)
    /// Fires its action once, when the node first joins the tree.
    case onAppear    // fires action on first graph construction (tracked on node)
    /// Fires its action when the observed value differs from the last value
    /// stored on the node.
    case onChange    // fires action when bound value changes (last value stored on node)
    /// Fires its action when the node leaves the tree.
    case onDisappear // fires action when node is removed from the tree
    /// `.task { }` — async work owned by the node: started when the node
    /// first appears, cancelled when it leaves the tree. The handle lives on
    /// the node (`_lifecycleTask`) because `body` rebuilds the closure every
    /// frame, so a handle captured in the modifier would be a different one
    /// by the time anything came to cancel it.
    case task
    /// Attaches a mouse-click handler, dispatched with rect-relative
    /// coordinates when the click lands inside the child's rect.
    case onClick     // attaches click handler (handler stored on FocusEngine)
    /// Attaches a hover handler fired on cursor enter/leave transitions
    /// over the child's rect.
    case onHover     // attaches hover handler (handler stored on FocusEngine)
    /// Attaches a handler for bracketed-paste payloads routed to the
    /// keyboard-focused subtree.
    case onPaste     // attaches paste handler (handler stored on FocusEngine)
    /// `.actions { ... }` attaches an `ActionScope` to the modifier
    /// node. The runtime's input dispatcher walks the focus chain to
    /// root collecting these scopes and matches input bindings against
    /// the aggregate. Scope is stored on the node's `_actionScope`
    /// field so the walker reads it without re-deriving from the
    /// modifier value.
    case actions(ActionScope)
    /// Environment-value setter. The closure applies the modifier's keyPath
    /// and value to a mutable `EnvironmentValues` during render so descendants
    /// observe the new value via `GraphContext.currentEnvironment`. Boxing as
    /// a closure keeps the ModifierEffect enum free of generic parameters
    /// (the keypath/value pair is type-erased at construction time).
    case environment((inout EnvironmentValues) -> Void)
}
extension ModifierEffect {
    /// Whether a view under this effect may measure another size than under
    /// `other`. Environment effects are closures, compared by what they set
    /// (`AttributeGraph.applyChange`).
    func sizesDifferently(from other: ModifierEffect) -> Bool {
        switch (self, other) {
        case (.padding(let insets), .padding(let others)): insets != others
        case (.border(_, _, let edges), .border(_, _, let others)): edges != others
        case (.frame(let width, let height, let minWidth, let maxWidth, let minHeight, let maxHeight, _),
              .frame(let otherWidth, let otherHeight, let otherMinWidth, let otherMaxWidth,
                     let otherMinHeight, let otherMaxHeight, _)):
            width != otherWidth || height != otherHeight || minWidth != otherMinWidth
                || maxWidth != otherMaxWidth || minHeight != otherMinHeight || maxHeight != otherMaxHeight
        case (.flexible(let axes, let grow), .flexible(let otherAxes, let otherGrow)):
            axes != otherAxes || grow != otherGrow
        case (.padding, _), (.border, _), (.frame, _), (.flexible, _), (.environment, _),
             (_, .padding), (_, .border), (_, .frame), (_, .flexible), (_, .environment): true
        default: false
        }
    }

    /// How a detached layer merges with the content it covers.
    ///
    /// Stated once, next to the effect it belongs to, so the renderer reads
    /// the decision instead of making it. The switch is exhaustive over the
    /// layering effects, so adding one forces an answer here rather than
    /// letting a call site copy whichever neighbour it was written beside.
    ///
    /// The distinction is not cosmetic: `.transparent` skips empty cells, so
    /// a *presentation's* own padding and inter-glyph gaps would let the
    /// background bleed through it, while *decoration* genuinely wants the
    /// content beneath to remain visible.
    var compositingStyle: Layer.LayerStyle {
        switch self {
        // Presentation — must occlude. Padding and inter-glyph gaps belong
        // to the panel, not to whatever it covers.
        case .modal: .opaque
        // Decoration — the content beneath is meant to stay visible.
        case .overlay, .backgroundView: .transparent
        // Every other effect is not a detached layer and never reaches the
        // compositor. Listed explicitly rather than via `default:` so adding
        // a layering effect is a compile error here instead of silently
        // inheriting whichever style happened to be the fallback.
        case .foreground, .background, .bold, .italic, .underline,
             .padding, .border, .frame, .flexible,
             .explicitID,
             .focusable, .focusScope, .prefersDefaultFocus, .onKeyPress, .onAppear, .onChange,
             .onDisappear, .onClick, .onHover, .onPaste, .actions,
             .environment, .task:
            .opaque
        }
    }

    /// Whether a node with this effect is found where its content is
    /// drawn: it draws nothing of its own and hands its child its whole
    /// rect — or, with a ``CarriedEffect``, moves it, or sizes it to its
    /// ideal size, past the rect if need be — so the cells its content
    /// covers are the only cells that are its own.
    ///
    /// The render walk gives such a node its child's rect once the child is
    /// drawn, so a handler on it — `.offset(x: 4).onTapGesture { … }` puts
    /// the tap on the offset's node — is reached where the view is drawn,
    /// not in the slot it left. A node that draws, insets or frames its
    /// content keeps the rect its container gave it.
    var isWhereItsContentIs: Bool {
        switch self {
        case .foreground, .background, .bold, .italic, .underline,
             .flexible, .explicitID,
             .focusable, .focusScope, .prefersDefaultFocus, .onKeyPress, .onAppear, .onChange,
             .onDisappear, .onClick, .onHover, .onPaste, .actions,
             .environment, .task:
            true
        // A border draws, padding and a frame size the content, and the
        // others draw a second subtree beside the first.
        case .padding, .border, .frame, .overlay, .backgroundView, .modal:
            false
        }
    }
}


// MARK: - View Body

/// Type-erased container for a view body node.
public final class ViewBodyInfo {
    /// The composite view's Swift type name, for debug output and the
    /// inspector.
    public var viewTypeName: String

    /// Creates the container recording the view's type name.
    public init(viewTypeName: String) {
        self.viewTypeName = viewTypeName
    }
}

/// The watches set on what a reader's closure read.
///
/// The closure runs on every pass, and a watch lasts until what it watches
/// changes: one set each time would pile up, a frame at a time, on state
/// that held still. So a size is watched once, until the closure is another
/// one or a watch fires.
struct ReaderWatch {
    private(set) var sizes: [Size] = []
    /// The size the closure was last run for, which a drain runs it for again.
    var lastSize: Size

    /// Whether `size` still needs a watch, noting that it now has one.
    mutating func begin(_ size: Size) -> Bool {
        guard !sizes.contains(size) else { return false }
        sizes.append(size)
        return true
    }

    mutating func reset() { sizes.removeAll() }
}
