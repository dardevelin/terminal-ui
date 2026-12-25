#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif
import Observation

/// Where a view type keeps its `@TerminalState` and `@TerminalEnvironment`
/// wrappers, for `AttributeGraph.bindProperties`.
enum BoundPropertyLayout {
    /// The type holds none.
    case none
    /// Each wrapper's location reference, at its offset in the value.
    case offsets([BoundPropertyField])
    /// Found by `Mirror` on every body.
    case reflected
}

/// One wrapper of a view type: the offset of its location reference in a
/// value of the type, and the wrapper's type, which knows the location's.
struct BoundPropertyField {
    let offset: Int
    let type: any GraphBoundProperty.Type
}

/// Persistent DAG of typed nodes — the core data structure.
///
/// First frame: builds the full tree from the view hierarchy.
/// Subsequent frames: reconciles in place — reuses existing nodes,
/// updates values, rebuilds only when structure changes.
public final class AttributeGraph: @unchecked Sendable {
    /// The tree's root node; nil until the first ``update(from:)`` builds it.
    public var root: AttributeNode?

    /// Counts ``update(from:)`` calls. State only changes between updates,
    /// so a subtree built from the same inputs within one generation is the
    /// same subtree — what lets a `WidthReader` skip rebuilding at a width it
    /// already holds.
    public private(set) var updateGeneration = 0

    /// Whether any node awaits re-evaluation. The runtime reads it before
    /// doing any frame work — false means the frame is skipped entirely,
    /// which is what makes idle cost zero.
    public var hasDirtyNodes: Bool {
        invalidations.hasPending || !dirtyQueue.isEmpty || !windowCommits.isEmpty
    }

    /// Creates an empty graph; the first ``update(from:)`` builds the tree.
    public convenience init() {
        self.init(wake: nil)
    }

    /// A graph whose observed-state changes raise `wake`, so the runtime's
    /// frame loop can sleep until one arrives.
    init(wake: WakeSignal?) {
        invalidations = InvalidationInbox(wake: wake)
    }

    // MARK: - Dirty queue (in-place drain)
    //
    // SwiftUI parity per WWDC23 *Discover Observation in SwiftUI*:
    //   "If a property that is used changes, the view will update."
    //
    // The view updates — not its parents, not its siblings. The
    // `update(from:)` path always walks from root, paying parent-
    // emission cost on the unchanged path. The dirty queue is the
    // bypass: every node a per-node `withObservationTracking` `onChange`
    // invalidated joins it; `drain()` re-evaluates only those nodes
    // in place.
    //
    // Keyed by `ObjectIdentifier(node)` so two enqueues of the same
    // node within a frame collapse to one body evaluation.
    //
    // Closures that drive the body re-eval are stashed on the node
    // itself (`bodyReplay`) so `drain` can invoke them without naming
    // the generic view type.
    private var dirtyQueue: [ObjectIdentifier: AttributeNode] = [:]
    /// The environment bound when the graph was last updated or drained —
    /// the root's environment, before any modifier in the tree applies.
    /// Recorded rather than read from `GraphContext` at use, because a reader
    /// rebuilt during measurement runs with the measurer's modifiers already
    /// applied to the bound environment, and applying the chain again on top
    /// would run a `transformEnvironment` edit twice.
    private(set) var baseEnvironment = EnvironmentValues()
    /// What each list's window changes in its own state — its offset, the
    /// selection it last followed — kept until the frame is drawn.
    ///
    /// A list is laid out more than once in a frame: the layout pass hands a
    /// stack's children the whole stack before render gives each its own
    /// slot. Written as each pass ran, the first pass's offset was what the
    /// last read, and the window followed the selection for a height it was
    /// never drawn at. Kept here, every pass reads the same state, the last —
    /// the one drawn — is what is kept, and the next update writes it.
    private var windowCommits: [ObjectIdentifier: () -> Void] = [:]

    /// Where each view type keeps its `@TerminalState` and
    /// `@TerminalEnvironment` wrappers, learned from the first value of it
    /// `bindProperties` sees.
    private var boundPropertyLayouts: [ObjectIdentifier: BoundPropertyLayout] = [:]

    /// Advances as each frame's update or drain begins, drain-only frames
    /// included, so the passes that lay a list out between two of them know
    /// they are one frame's — see `buildRowWindow`.
    private(set) var frame = 0

    /// Re-entrancy guard: a `drain()` reached from inside a drain's body
    /// evaluation returns at once and leaves the work to the outer one.
    private var draining: Bool = false

    /// Nodes invalidated since the last update or drain, by `onChange` on
    /// any thread or by the main actor. The main actor moves them into the
    /// dirty queue at the start of its next ``update(from:)`` or ``drain()``.
    private let invalidations: InvalidationInbox

    /// Where a change to what a node read is posted — what a
    /// ``TimelineScheduler`` posts a timeline to when its date comes.
    var invalidationInbox: InvalidationInbox { invalidations }

    /// Marks every invalidated node and queues it for ``drain()``.
    private func applyInvalidations() {
        for (_, posted) in invalidations.take() where !posted.isRetired {
            // A canvas posts itself for what its renderer read: the renderer
            // runs again, and no body need. Queued, so the drain says there
            // is a frame to draw; it has no body to replay.
            if let raster = posted.canvasRaster {
                raster.needsRender = true
                dirtyQueue[ObjectIdentifier(posted)] = posted
                continue
            }
            // Colours that have moved are drawn anew, over the same content.
            if case .colorCycle = posted.carriedEffect {
                dirtyQueue[ObjectIdentifier(posted)] = posted
                continue
            }
            let node = Self.rerun(for: posted)
            if node.readerWatch != nil {
                node.readerWatch?.reset()
                node._readerBuild = nil
            }
            node.markDirty()
            dirtyQueue[ObjectIdentifier(node)] = node
        }
    }

    /// The node whose closure runs again when `posted` was: a body, or a
    /// reader's. A ForEach posts itself for what its row closure read (see
    /// `trackingRow`), and what holds it is what runs again.
    private static func rerun(for posted: AttributeNode) -> AttributeNode {
        var node = posted
        while node.bodyReplay == nil, node.readerWatch == nil, let parent = node.parent {
            node = parent
        }
        return node
    }

    /// A node a reconciliation replaced no longer belongs to the tree, and
    /// re-evaluating it would only feed a subtree nothing renders.
    private func isAttached(_ node: AttributeNode) -> Bool {
        !node.isRetired && (node.parent != nil || node === root)
    }

    /// Re-evaluate every node that became dirty since the last drain.
    /// Walks NO part of the tree outside the dirty nodes themselves —
    /// that's the parity claim.
    ///
    /// - Returns: Whether a frame should be drawn: `true` when anything was
    ///   due — a body to re-evaluate, a `Canvas` whose renderer must run
    ///   again, or work left for an enclosing drain to take — and `false`
    ///   when nothing was. It does not say that the drawn frame will
    ///   differ: a body may build what it built before, and what reaches
    ///   the screen is decided when the frame is compared with the last.
    @discardableResult
    public func drain() -> Bool {
        if !draining { frame += 1 }
        commitWindows()
        applyInvalidations()
        guard !dirtyQueue.isEmpty else { return false }
        guard !draining else {
            // Re-entry from within an ongoing drain — let the outer
            // call pick up the new work on its next loop.
            return true
        }
        #if DEBUG
        dirtyDrainCount += 1
        #endif
        baseEnvironment = GraphContext.currentEnvironment ?? EnvironmentValues()
        draining = true
        defer { draining = false }

        // Snapshot + clear so a body that re-arms its own observation
        // can enqueue itself for the *next* drain instead of looping.
        let pending = dirtyQueue
        dirtyQueue.removeAll(keepingCapacity: true)

        for (_, node) in pending {
            // Node may have been detached between markDirty and drain
            // (e.g. parent flipped an if/else branch). Skip silently.
            guard isAttached(node) else { continue }
            GraphContext.$currentEnvironment.withValue(environment(at: node)) {
                if let replay = node.bodyReplay {
                    replay(self, node)
                } else if let size = node.readerWatch?.lastSize {
                    // Layout builds it again for the size it has then; built
                    // here, what it presents is there for the next key.
                    node.geometryRebuilder?(size, node)
                    node.isDirty = false
                }
            }
        }

        // Re-stamp — drained composites may have grown or shrunk
        // `.viewBody` descendants, and changed what they read, while their
        // bodies re-evaluated. Same rationale as `update(from:)`.
        if let r = root {
            stampSubtree(r)
        }
        return true
    }

    #if DEBUG
    // Frame-stat counters wired into the invalidation hot path.
    // Tests assert against these to pin parity claims; release builds
    // elide the entire #if DEBUG block so consumers pay nothing.
    //
    // bodyEvaluationCount — every composite body run inside a
    //   `withObservationTracking` scope (both `evaluateBody` and the
    //   first-build path in `constructComposite`).
    // rootWalkCount       — every call to `update(from:)`; the
    //   `drain()` path bypasses this.
    // dirtyDrainCount     — every `drain()` cycle that re-evaluated
    //   one or more dirty nodes in place.
    /// Composite bodies run inside an observation scope since the last
    /// ``resetFrameStats()`` — both first builds and re-evaluations. Debug
    /// builds only.
    public private(set) var bodyEvaluationCount: Int = 0
    /// Full root reconciliations (``update(from:)`` calls) since the last
    /// reset; the in-place ``drain()`` path never increments it. Debug
    /// builds only.
    public private(set) var rootWalkCount: Int = 0
    /// ``drain()`` cycles that re-evaluated at least one dirty node in place
    /// since the last reset. Debug builds only.
    public private(set) var dirtyDrainCount: Int = 0

    /// Reset every counter to zero. Tests call this between scenarios.
    public func resetFrameStats() {
        bodyEvaluationCount = 0
        rootWalkCount = 0
        dirtyDrainCount = 0
        lastFiredKeypath = nil
    }

    /// Snapshot of the current dirty-queue keys. Used by tests to
    /// assert that an observable mutation routed to exactly one
    /// composite node, not the entire ancestor chain. The queue is
    /// drained on `drain()`, so call this before draining to inspect
    /// what's pending.
    public var dirtyQueueNodeIDs: [NodeID] {
        dirtyQueue.merging(invalidations.posted) { queued, _ in queued }.values.map { $0.id }
    }

    /// The keypath that fired the most recent observation `willSet`,
    /// if AttributeGraph captured it. Today this is always `nil` —
    /// surfacing `ObservationTracking.changed` (currently
    /// `@_spi(SwiftUI)`) is the parity-completion work tracked
    /// separately. Reading this in tests pins the gap so it doesn't
    /// silently regress to "good enough" again.
    public private(set) var lastFiredKeypath: AnyKeyPath?
    #endif

    // MARK: - Public API

    /// Build or update the graph from a view tree.
    ///
    /// - Returns: Always `true`: a frame should be drawn after an update. A
    ///   new modifier value, a padding or a value read from the environment
    ///   changes what a frame shows without changing any node's value, so
    ///   the graph cannot know that the frame is the same until it is drawn
    ///   and compared with the last. In 2.12 and earlier this reported
    ///   whether a node's value changed, and missed those.
    @discardableResult
    public func update<V: TerminalView>(from view: V) -> Bool {
        frame += 1
        commitWindows()
        applyInvalidations()
        updateGeneration += 1
        baseEnvironment = GraphContext.currentEnvironment ?? EnvironmentValues()
        #if DEBUG
        rootWalkCount += 1
        #endif
        let updated = root.map { canUpdateInPlaceTyped($0, from: view) && updateNode($0, from: view) } ?? false
        if !updated {
            // A root of another type is another view, rebuilt as a child of
            // another type is (`replaceChild`): the outgoing tree disappears
            // before the incoming one appears.
            if let existing = root { fireDisappear(on: existing) }
            root = constructNode(for: view, id: .root)
        }
        // The walk re-evaluated what it reached; anything it left dirty
        // still belongs to the next drain.
        let stillDue = { (node: AttributeNode) in node.isDirty && self.isAttached(node) }
        if dirtyQueue.values.contains(where: stillDue) {
            dirtyQueue = dirtyQueue.filter { stillDue($0.value) }
        } else {
            dirtyQueue.removeAll(keepingCapacity: true)
        }
        // Stamp `_containsViewBody` bottom-up so `GraphMeasurer.containsViewBody`
        // is O(1) on the measurement hot path. Reconciliation may have added
        // or removed `.viewBody` descendants — the structure is now settled
        // for the upcoming render walk, so this is the right moment to refresh.
        if let r = root {
            stampSubtree(r)
        }
        return true
    }

    /// Recompute and store `_containsViewBody` and `_readsEnvironmentBelow`
    /// for `node` and every descendant. Bottom-up so a parent's value
    /// reflects freshly computed children. Called once per `update(from:)`
    /// and `drain()` after reconciliation completes; cheap because every
    /// descendant write is `Bool? = ...`.
    @discardableResult
    private func stampSubtree(_ node: AttributeNode)
        -> (containsViewBody: Bool, readsEnvironment: Bool, holdsPresentation: Bool)
    {
        var containsViewBody = false
        var readsEnvironment = !node.environmentReads.isEmpty || node.geometryRebuilder != nil
            || node.rowWindowRebuilder != nil || node.canvas != nil
        var holdsPresentation = false
        if case .viewBody = node.kind {
            containsViewBody = true
        }
        if case .modifier(.modal) = node.kind {
            holdsPresentation = true
        }
        for child in node.children {
            // Don't stop early — every descendant still needs stamping.
            let below = stampSubtree(child)
            containsViewBody = containsViewBody || below.containsViewBody
            readsEnvironment = readsEnvironment || below.readsEnvironment
            holdsPresentation = holdsPresentation || below.holdsPresentation
        }
        node._containsViewBody = containsViewBody
        node._readsEnvironmentBelow = readsEnvironment
        node._holdsPresentationBelow = holdsPresentation
        return (containsViewBody, readsEnvironment, holdsPresentation)
    }

    /// Whether a body due to run again — posted by a change to what it
    /// read, or queued for the next drain — holds a presentation's host
    /// below it, presented or not, and so may present or dismiss
    /// something. A host below a nested body counts: the outer body may
    /// hand the inner one what decides it.
    var dueBodiesHoldPresentations: Bool {
        let holds = { (posted: AttributeNode) -> Bool in
            Self.holdsPresentation(Self.rerun(for: posted))
        }
        return dirtyQueue.values.contains(where: holds) || invalidations.containsPosted(where: holds)
    }

    /// `node._holdsPresentationBelow`, found by a walk for a node built
    /// since the last stamp — a reader's content, built during layout.
    private static func holdsPresentation(_ node: AttributeNode) -> Bool {
        if let stamped = node._holdsPresentationBelow { return stamped }
        var holds = false
        if case .modifier(.modal) = node.kind { holds = true }
        for child in node.children where holdsPresentation(child) {
            holds = true
        }
        node._holdsPresentationBelow = holds
        return holds
    }

    // MARK: - Body Evaluation with Observation

    /// Runs `view.body` for `node` with Observation tracking.
    ///
    /// `withObservationTracking` records every `@Observable` property the
    /// body reads. When one of them changes, `onChange` fires — once, on
    /// whatever thread made the change — and all it can reach is the inbox.
    /// `weak` captures keep a node the graph has since dropped, and a graph
    /// that is gone, from being kept alive by state they once read.
    private func trackedBody<V: TerminalView>(of view: V, for node: AttributeNode) -> V.Body {
        #if DEBUG
        bodyEvaluationCount += 1
        #endif
        weak let weakNode: AttributeNode? = node
        weak let inbox: InvalidationInbox? = invalidations

        // `withValue` restores the prior binding on exit (regardless of
        // throw) and isolates it to this task — `Task.detached` callers
        // cannot observe these values.
        node.environmentReads.removeAll(keepingCapacity: true)
        let view = bindProperties(of: view, to: node)
        let body: V.Body = GraphContext.$currentNode.withValue(node) {
            GraphContext.$currentGraph.withValue(self) {
                withObservationTracking {
                    view.body
                } onChange: {
                    if let node = weakNode {
                        inbox?.post(node)
                    }
                }
            }
        }
        // `drain()` re-runs the body from the last view value, without the
        // generic `V` in scope.
        node.bodyReplay = { graph, target in
            guard let storedAny = target.lastInputView, let stored = storedAny as? V else { return }
            graph.evaluateBody(node: target, view: stored)
        }
        return body
    }

    /// Points every `@TerminalState` and `@TerminalEnvironment` that `view`
    /// holds at `node`, before its body runs, so the closures the body
    /// makes reach the node whenever they run — the wrappers are what they
    /// capture, with `self`.
    ///
    /// SwiftUI finds a view's dynamic properties at its type's field
    /// offsets. Swift has no public way to those, and `Mirror`, which finds
    /// the wrappers, costs microseconds a body — more than many bodies cost.
    /// So it is asked once per type (`learnLayout`), and each body after
    /// reads the wrappers' location references straight out of the value.
    ///
    /// Returns the view to run the body of: `view`, or, when it is already
    /// in another place of the tree — one value put in a stack twice — a
    /// copy with locations of its own, so each place keeps its own state.
    private func bindProperties<V: TerminalView>(of view: V, to node: AttributeNode) -> V {
        switch boundPropertyLayouts[ObjectIdentifier(V.self)] ?? learnLayout(of: view) {
        case .none:
            return view
        case .offsets(let fields):
            let isElsewhere = withUnsafeBytes(of: view) { bytes in
                var isElsewhere = false
                for field in fields {
                    let location = field.type.location(at: bytes.loadUnaligned(fromByteOffset: field.offset,
                                                                               as: UnsafeRawPointer.self))
                    if let owner = location.node, owner !== node, !owner.isRetired {
                        isElsewhere = true
                        break
                    }
                    location.bind(to: node, in: self)
                }
                return isElsewhere
            }
            return isElsewhere ? bindCopy(of: view, fields: fields, to: node) : view
        case .reflected:
            for case let property as any GraphBoundProperty in Mirror(reflecting: Self.holder(of: view)).children.map(\.value) {
                property.location.bind(to: node, in: self)
            }
            return view
        }
    }

    /// A copy of `view` whose locations are new ones, bound to `node`.
    ///
    /// Each field's word is a strong reference the copy owns (`learnLayout`
    /// found the location's address there), so the one written over is
    /// released and the one written is retained.
    private func bindCopy<V: TerminalView>(of view: V, fields: [BoundPropertyField], to node: AttributeNode) -> V {
        var copy = view
        withUnsafeMutableBytes(of: &copy) { bytes in
            for field in fields {
                let shared = bytes.loadUnaligned(fromByteOffset: field.offset, as: UnsafeRawPointer.self)
                let own = field.type.location(at: shared).unbound()
                own.bind(to: node, in: self)
                bytes.storeBytes(of: UnsafeRawPointer(Unmanaged.passRetained(own as AnyObject).toOpaque()),
                                 toByteOffset: field.offset, as: UnsafeRawPointer.self)
                Unmanaged<AnyObject>.fromOpaque(shared).release()
            }
        }
        return copy
    }

    /// The value whose stored properties are `view`'s wrappers: the
    /// modifier, for a modifier with a body — the view the graph evaluates
    /// pairs it with its content, whose wrappers are the content's own.
    private static func holder<V: TerminalView>(of view: V) -> Any {
        (view as? any _BoundPropertyHolder)?.boundPropertyHolder ?? view
    }

    /// Finds the wrappers `view` holds with `Mirror`, and then where in a
    /// value of its type their location references lie: the one word of the
    /// value's bytes holding each reference's address. A struct's stored
    /// properties are at the same offsets in every value of its type, so
    /// those offsets serve every later value. A layout this cannot read for
    /// certain — a class or enum view, or an address that is not in exactly
    /// one word — is reflected on every body instead. A holder held inline
    /// in a struct view is searched for in the view's own bytes, which hold
    /// its stored properties.
    private func learnLayout<V: TerminalView>(of view: V) -> BoundPropertyLayout {
        let mirror = Mirror(reflecting: Self.holder(of: view))
        let properties = mirror.children.compactMap { $0.value as? any GraphBoundProperty }
        let layout: BoundPropertyLayout
        if properties.isEmpty {
            layout = .none
        } else if mirror.displayStyle == .struct, Mirror(reflecting: view).displayStyle == .struct,
                  let fields = Self.fields(of: properties, in: view) {
            layout = .offsets(fields)
        } else {
            layout = .reflected
        }
        boundPropertyLayouts[ObjectIdentifier(V.self)] = layout
        return layout
    }

    private static func fields<V>(of properties: [any GraphBoundProperty], in view: V) -> [BoundPropertyField]? {
        withUnsafeBytes(of: view) { bytes in
            let wordSize = MemoryLayout<UInt>.size
            guard bytes.count >= wordSize else { return nil }
            let wordOffsets = stride(from: 0, through: bytes.count - wordSize, by: MemoryLayout<UInt>.alignment)
            var fields: [BoundPropertyField] = []
            for property in properties {
                let address = UInt(bitPattern: ObjectIdentifier(property.location))
                let matches = wordOffsets.filter { bytes.loadUnaligned(fromByteOffset: $0, as: UInt.self) == address }
                guard matches.count == 1, let offset = matches.first else { return nil }
                fields.append(BoundPropertyField(offset: offset, type: type(of: property)))
            }
            return fields
        }
    }

    /// Builds one of a ForEach's rows from its closure, tracking what the
    /// closure reads. The closure runs while the graph reconciles, after the
    /// body holding the ForEach returned, so its reads belonged to no body's
    /// tracking: a row that read the selection kept its old mark when only
    /// the selection changed. A change posts `node`, the ForEach, and
    /// `applyInvalidations` runs the body holding it. Only the closure is
    /// tracked here, not the bodies of the row views it returns, which
    /// track their own.
    func trackingRow<Row>(of node: AttributeNode, _ build: () -> Row) -> Row {
        weak let weakNode: AttributeNode? = node
        weak let inbox: InvalidationInbox? = invalidations
        return withObservationTracking(build) {
            if let node = weakNode {
                inbox?.post(node)
            }
        }
    }

    /// Re-evaluates a composite's body and reconciles its child against it.
    func evaluateBody<V: TerminalView>(node: AttributeNode, view: V) {
        let body = trackedBody(of: view, for: node)

        // Update or create child from body result
        if !node.children.isEmpty {
            updateChild(at: 0, of: node, from: body)
        } else {
            let childNode = constructNode(for: body, id: node.id.appending(.index(0)))
            childNode.parent = node
            node.children = [childNode]
        }

        node.isDirty = false
    }

    // MARK: - In-Place Update

    /// Updates `parent.children[index]` from `view`, or builds it again when
    /// the node there cannot become what `view` says.
    func updateChild<V: TerminalView>(at index: Int, of parent: AttributeNode, from view: V) {
        let child = parent.children[index]
        if !updateNode(child, from: view) {
            replaceChild(at: index, of: parent) { constructNode(for: view, id: child.id) }
        }
    }

    /// ``updateChild(at:of:from:)`` for a view known only as `Any`.
    func updateAnyChild(at index: Int, of parent: AttributeNode, from view: Any) {
        if let view = view as? any TerminalView {
            updateChild(at: index, of: parent, from: view)
        }
    }

    /// Updates an existing node with a new view value, in place, with no
    /// allocation. False when the node is of another kind than `view` builds
    /// — a split collapsed to one pane, a scroll view with other axes: it is
    /// then as it was, and the caller, which holds its parent, builds the
    /// subtree again. An update that quietly did nothing left the old view
    /// on screen.
    func updateNode<V: TerminalView>(_ node: AttributeNode, from view: V) -> Bool {
        // Try to update primitives in place
        if updatePrimitive(node, from: view) {
            return true
        }

        // Layout containers — update children in place
        if let vstack = view as? any _GraphVStack {
            if case .layout(let info) = node.kind, info.kind == .vstack {
                updateLayout(of: node, to: Self.layoutInfo(of: vstack))
                updateLayoutChildren(node, from: vstack.graphChildren())
                return true
            }
        }
        if let hstack = view as? any _GraphHStack {
            if case .layout(let info) = node.kind, info.kind == .hstack {
                updateLayout(of: node, to: Self.layoutInfo(of: hstack))
                updateLayoutChildren(node, from: hstack.graphChildren())
                return true
            }
        }

        if let zstack = view as? any _GraphZStack {
            if case .layout(let info) = node.kind, info.kind == .zstack {
                updateLayout(of: node, to: Self.layoutInfo(of: zstack))
                updateLayoutChildren(node, from: zstack.graphChildren())
                return true
            }
        }

        // Modifiers — update effect + child + extra child
        if let modified = view as? any _GraphModified {
            if case .modifier = node.kind {
                let graphModifier = modified.graphEffect()
                let newEffect = graphModifier.effect
                applyChange(graphModifier, to: node)

                // Keep focusable flag in sync: `.focusable(_:)` can turn it off.
                if case .focusable = newEffect {
                    node.isFocusable = true
                } else {
                    node.isFocusable = false
                }
                // same env-apply window as constructModifier so
                // descendant body re-evaluations during update see the
                // ancestor's environment value, not the default.
                withEnvironmentApplied(of: node) {
                    // A base child minted under another slot is another
                    // view: `.id` with a new value names a new one.
                    if let child = node.children.first {
                        let slot = Self.baseChildComponent(of: newEffect)
                        if child.id.path.last != slot || !modified.updateChild(child, graph: self) {
                            replaceChild(at: 0, of: node) {
                                modified.constructChildNode(id: node.id.appending(slot), graph: self)
                            }
                        }
                    }

                    // The overlay, background or modal content. What is
                    // there is updated and never built beside it: building
                    // runs `onAppear` and starts tasks.
                    let extraID = node.id.appending(.index(1))
                    if node.children.count > 1 {
                        if !modified.hasExtraChild {
                            fireDisappear(on: node.children[1])
                            node.children.removeLast()
                            invalidateMeasurementCache(from: node)
                        } else if !modified.updateExtraChild(node.children[1], graph: self) {
                            replaceChild(at: 1, of: node) {
                                modified.constructExtraChild(id: extraID, graph: self)
                            }
                        }
                    } else if modified.hasExtraChild {
                        let extraChild = modified.constructExtraChild(id: extraID, graph: self)
                        extraChild.parent = node
                        node.children.append(extraChild)
                        invalidateMeasurementCache(from: node)
                    }
                }

                // Lifecycle dispatch on every update — onChange compares
                // current vs stored value here; onAppear is a no-op past
                // the first frame; onDisappear refreshes its captured action.
                modified.fireLifecycle(on: node)

                node.isDirty = false
                return true
            }
        }

        // Conditional — check if branch changed
        if let cond = view as? any _GraphConditional {
            cond.updateConditionalNode(node, graph: self)
            return true
        }

        // ForEach — update children from data
        if let forEach = view as? any _GraphForEach {
            forEach.updateForEachNode(node, graph: self)
            return true
        }

        // ScrollView — update single child
        if let scroll = view as? any _GraphScrollView {
            if node.kind.isLayout(.scroll(scroll.scrollAxes)) {
                node.scrollShowsIndicators = scroll.showsIndicators
                if !node.children.isEmpty {
                    updateAnyChild(at: 0, of: node, from: scroll.graphChild())
                }
                node.isDirty = false
                return true
            }
        }

        // SplitView — its root is read by a body, which watches it; what
        // that body builds is reconciled pane by pane (`updateSplitChildren`).
        if let split = view as? any _GraphSplitView {
            return updateNode(node, from: SplitRoot(state: split.state))
        }
        if let split = view as? SplitTree {
            switch split.root {
            case .leaf(let pane, _):
                // One pane has no split around it: the node is the pane's.
                return canUpdateInPlace(node, from: pane) && updateAnyView(node, from: pane)
            case .split(let axis, let children, let ratios):
                guard node.kind.isLayout(.split(axis)) else { return false }
                updateSplitChildren(node, from: children, ratios: ratios, state: split.state, path: [])
                node.isDirty = false
                return true
            }
        }

        // GeometryReader — refresh the closure so captures (like an updated
        // `text` binding) stay in sync. The renderer invokes the rebuilder
        // each frame; post-it updates the existing child in place
        // rather than replacing it, so identity survives across renders.
        if let geom = view as? any _GraphGeometryReader {
            node.readerSizing = geom.sizing
            node.geometryRebuilder = makeGeometryRebuilder(geom, childID: node.id.appending(.index(0)))
            // A new closure may build other content at the same width: a
            // drain hands one over without a new update generation, and the
            // memo of the old closure's build would keep its content.
            node._readerBuild = nil
            node.readerWatch?.reset()
            node.isDirty = false
            return true
        }

        // A list's window — like a reader, its rows are built by the pass
        // that knows the width; here it only takes the fresh closures.
        if let rowWindow = view as? any _GraphRowWindow {
            installRowWindow(rowWindow, on: node)
            node.isDirty = false
            return true
        }

        // Composite view — re-evaluate body with observation tracking,
        // unless we can prove inputs and observed state are unchanged.
        //
        // Two invalidation gates (mirrors SwiftUI per WWDC21 + SE-0395):
        //
        // Value-equality gate: if the new view value compares equal to
        // the cached one AND no @Observable property this body read
        // has been mutated (`!isDirty`), skip body re-evaluation
        // entirely. Three paths into the compare, in order: the
        // user-supplied `==` from `.equatable()`, the user's own
        // `Equatable` conformance, and Mirror-based field-wise compare.
        //
        // Observation gate: per-node `withObservationTracking`
        // overrides the value-equality gate. If `node.isDirty`, the
        // body re-runs even for equal inputs — some property the body
        // depends on has changed and the rendered output may differ.
        //
        // Reflective-compare path — extends the skip-condition to ALL
        // composite views, not just `.equatable()`-wrapped ones.
        // SwiftUI does this automatically per WWDC21 *Demystify SwiftUI*:
        //   "SwiftUI will keep around a copy of the value to perform a
        //    comparison and know if the view has changed."
        //
        // Order:
        //   1. `_EquatableTerminalView` wrapper → existing `==` path
        //      (fast, exact).
        //   2. Else → Mirror-based field-wise compare via reflectiveEqual.
        //   3. Either way: !isDirty AND !subtreeIsDirty AND !children.isEmpty
        //      → skip body.
        //
        // Equal inputs say nothing about the environment, which reaches a
        // body without passing through them. A skipped body whose own reads
        // changed runs anyway, and the bodies below it whose reads changed
        // run in place (`refreshEnvironmentReaders`).
        if !(V.Body.self == Never.self) {
            var inputsEqual = false
            if let eq = view as? any _EquatableTerminalView {
                if let cached = node.lastEquatableInput as? any _EquatableTerminalView {
                    inputsEqual = eq._equatableContentEqual(to: cached)
                }
                node.lastEquatableInput = eq
            } else if let cached = node.lastInputView {
                inputsEqual = AttributeGraph.reflectiveEqual(view, cached)
            }
            node.lastInputView = view
            if inputsEqual && !node.isDirty && !subtreeIsDirty(node) && !node.children.isEmpty {
                let environment = GraphContext.currentEnvironment ?? EnvironmentValues()
                if !node.environmentReadsDiffer(from: environment) {
                    refreshEnvironmentReaders(below: node, in: environment)
                    return true
                }
            }
            evaluateBody(node: node, view: view)
            return true
        }
        return false
    }

    /// Takes a stack's new spacing and alignment.
    private func updateLayout(of node: AttributeNode, to info: LayoutInfo) {
        guard case .layout(let old) = node.kind,
              old.spacing != info.spacing || old.alignment != info.alignment else { return }
        node.kind = .layout(info)
        invalidateMeasurementCache(from: node)
    }

    /// Takes a modifier's new effect, and forgets the sizes measured under
    /// the old one when the two size differently: the node's and its
    /// ancestors', and, when text below lays out by other rules now, those
    /// of everything beneath it.
    private func applyChange(_ modifier: GraphModifier, to node: AttributeNode) {
        let oldEffect = node.kind
        let resizes = node.carriedEffect != modifier.carriedEffect
            || node.presentationPlacement != modifier.placement
        node.apply(modifier)
        guard case .modifier(let old) = oldEffect else { return }
        if case .environment(let applyOld) = old, case .environment(let applyNew) = modifier.effect {
            // An environment modifier is a closure, which cannot be compared:
            // what it does to the values text is laid out by can.
            var before = GraphContext.currentEnvironment ?? EnvironmentValues()
            var after = before
            applyOld(&before)
            applyNew(&after)
            if TextRowOptions(before) != TextRowOptions(after) {
                invalidateMeasurementCache(below: node)
                invalidateMeasurementCache(from: node)
            }
        } else if resizes || old.sizesDifferently(from: modifier.effect) {
            invalidateMeasurementCache(from: node)
        }
    }

    /// Update primitive values in place — no allocation.
    /// Always clears isDirty after a successful match.
    func updatePrimitive<V: TerminalView>(_ node: AttributeNode, from view: V) -> Bool {
        if let text = view as? Text {
            if case .primitive(.text(let old)) = node.kind {
                if old != text.spans {
                    node.kind = .primitive(.text(text.spans))
                    // Invalidate cached measurements on this node and up the
                    // ancestor chain — text content drives height via
                    // wrapping, and parent stack heights depend on children.
                    // Without the walk, an enclosing VStack/HStack keeps its
                    // pre-change height cached. Surfaced as a PromptInput
                    // soft-wrap regression once made the node persist
                    // instead of being rebuilt each frame. We invalidate
                    // cache fields only — not `isDirty` — to avoid
                    // ricocheting back into reconciliation paths that read
                    // dirtiness as a structural-change signal.
                    invalidateMeasurementCache(from: node)
                }
                node.isDirty = false
                return true
            }
        }
        if let spacer = view as? Spacer {
            if case .primitive(.spacer) = node.kind {
                if node.spacerMinLength != spacer.minLength {
                    node.spacerMinLength = spacer.minLength
                    invalidateMeasurementCache(from: node)
                }
                node.isDirty = false
                return true
            }
        }
        if let bar = view as? ProgressBar {
            if case .primitive(.progressBar(let value, let label, let filled, let empty)) = node.kind {
                if value != bar.value || label != bar.label || filled != bar.filled || empty != bar.empty {
                    node.kind = .primitive(.progressBar(
                        value: bar.value, label: bar.label, filled: bar.filled, empty: bar.empty
                    ))
                    if label != bar.label { invalidateMeasurementCache(from: node) }
                }
                node.isDirty = false
                return true
            }
        }
        if view is Divider {
            if case .primitive(.divider) = node.kind {
                node.isDirty = false
                return true
            }
        }
        if let bufferView = view as? BufferView {
            if case .primitive(.cellBuffer(let old)) = node.kind {
                node.kind = .primitive(.cellBuffer(bufferView.buffer))
                if old.width != bufferView.buffer.width || old.height != bufferView.buffer.height {
                    invalidateMeasurementCache(from: node)
                }
                node.isDirty = false
                return true
            }
        }
        if let spinner = view as? Spinner {
            if case .primitive(.spinner(let frame, let style)) = node.kind {
                if frame != spinner.frame || style != spinner.style {
                    node.kind = .primitive(.spinner(frame: spinner.frame, style: spinner.style))
                    if style != spinner.style { invalidateMeasurementCache(from: node) }
                }
                node.isDirty = false
                return true
            }
        }
        // A canvas is an `.empty` leaf carrying its renderer (see
        // `AttributeNode.canvas`), so either view takes over the other's node.
        if view is EmptyView {
            if case .primitive(.empty) = node.kind {
                if node.canvas != nil {
                    node.canvas = nil
                    node.canvasRaster = nil
                    invalidateMeasurementCache(from: node)
                }
                node.isDirty = false
                return true
            }
        }
        if let canvas = view as? Canvas {
            if case .primitive(.empty) = node.kind {
                if node.canvasRaster == nil {
                    node.canvasRaster = CanvasRaster(inbox: invalidations)
                    invalidateMeasurementCache(from: node)
                }
                // A renderer is a closure, which cannot be compared: the new
                // one is taken, and draws the next frame.
                node.canvas = canvas
                node.canvasRaster?.needsRender = true
                node.isDirty = false
                return true
            }
        }
        return false
    }

    /// Update layout container children in place.
    /// When counts match, verifies type compatibility before in-place update.
    /// If a child's type changed (e.g., conditional branch flip), that child
    /// is rebuilt rather than updated in place — prevents state leakage.
    func updateLayoutChildren(_ node: AttributeNode, from newChildren: [Any]) {
        if node.children.count == newChildren.count {
            for (i, newChild) in newChildren.enumerated() {
                let existing = node.children[i]
                if !canUpdateInPlace(existing, from: newChild) || !updateAnyView(existing, from: newChild) {
                    replaceChild(at: i, of: node) {
                        constructAnyView(newChild, id: node.id.appending(.index(i)))
                    }
                }
            }
        } else {
            // Child count changed — rebuild all children. Fire disappear
            // on every detached subtree first so onDisappear closures
            // observe the removal.
            for old in node.children { fireDisappear(on: old) }
            node.children.removeAll(keepingCapacity: true)
            for (i, child) in newChildren.enumerated() {
                let childID = node.id.appending(.index(i))
                let childNode = constructAnyView(child, id: childID)
                childNode.parent = node
                node.children.append(childNode)
            }
            invalidateMeasurementCache(from: node)
        }
        node.isDirty = false
    }

    /// Reconciles a `ForEach`'s rows with `data`, matching them by `key`.
    ///
    /// A row whose key is still there is updated in place, wherever it moved
    /// to. A row whose key is gone leaves the tree as any other removed
    /// subtree does, through `fireDisappear`, and before a row this update
    /// adds is built: an outgoing row's `onDisappear` runs before an incoming
    /// one's `onAppear`, as when an `if` switches branch.
    ///
    /// Each old row is matched once, so the rows kept are distinct, and kept
    /// as many as there were with nothing added means none left: an unchanged
    /// frame or a reorder, settled without building a set. A reorder is still
    /// a change, though no row was built or dropped: the frame draws the rows
    /// somewhere else, and a stack's size can follow their order — an
    /// `HStack` measures only the rows that start inside its width, and hands
    /// the columns an even split of its spare width leaves over to the first
    /// of its flexible rows. A key the data
    /// repeats takes the next old row with that key, or a new one, as the
    /// first build gave each occurrence its own.
    func updateKeyedChildren<Data: RandomAccessCollection, Row: TerminalView>(
        _ node: AttributeNode,
        from data: Data,
        key: (Data.Element) -> AnyHashable,
        row: (Data.Element) -> Row
    ) {
        var existing: [AnyHashable: AttributeNode] = [:]
        existing.reserveCapacity(node.children.count)
        var repeated: [AnyHashable: [AttributeNode]] = [:]
        for child in node.children {
            guard case .explicit(let childKey)? = child.id.path.last else { continue }
            if existing[childKey] == nil {
                existing[childKey] = child
            } else {
                repeated[childKey, default: []].append(child)
            }
        }

        var kept: [AttributeNode] = []
        kept.reserveCapacity(data.count)
        var inserted: [(position: Int, element: Data.Element, key: AnyHashable)] = []
        for (position, element) in data.enumerated() {
            let elementKey = key(element)
            guard let match = existing.removeValue(forKey: elementKey) else {
                inserted.append((position, element, elementKey))
                continue
            }
            if var others = repeated[elementKey], !others.isEmpty {
                existing[elementKey] = others.removeFirst()
                repeated[elementKey] = others
            }
            let view = trackingRow(of: node) { row(element) }
            if updateNode(match, from: view) {
                kept.append(match)
            } else {
                fireDisappear(on: match)
                let fresh = constructNode(for: view, id: match.id)
                fresh.parent = node
                kept.append(fresh)
            }
        }

        if inserted.isEmpty, kept.count == node.children.count {
            guard !kept.elementsEqual(node.children, by: ===) else { return }
            node.children = kept
            invalidateMeasurementCache(from: node)
            return
        }

        let staying = Set(kept.map(ObjectIdentifier.init))
        for old in node.children where !staying.contains(ObjectIdentifier(old)) {
            fireDisappear(on: old)
        }

        var merged: [AttributeNode] = []
        merged.reserveCapacity(kept.count + inserted.count)
        var nextKept = kept.startIndex
        for entry in inserted {
            while merged.count < entry.position {
                merged.append(kept[nextKept])
                nextKept += 1
            }
            let view = trackingRow(of: node) { row(entry.element) }
            let fresh = constructNode(for: view, id: node.id.appending(.explicit(entry.key)))
            fresh.parent = node
            merged.append(fresh)
        }
        merged.append(contentsOf: kept[nextKept...])
        node.children = merged
        invalidateMeasurementCache(from: node)
    }

    /// Invalidate cached width/height on `node` and every ancestor, since
    /// each one's measured size is built from this one's.
    ///
    /// Owed by every change to what a node measures: its text, and the
    /// children it holds. A `ForEach` that gained an element without this
    /// kept its old height, and a scroll view, which sizes its content by
    /// measuring it, drew the log without the line appended to it.
    ///
    /// The walk used to stop at the first non-layout ancestor, on the grounds
    /// that modifiers pass through. Passing through is exactly why they must
    /// be invalidated: a modifier's cached size is its child's size. A
    /// `Text(…).foreground(…)` whose text changed left the foreground node
    /// answering with the old width, and Storybook's detail column kept the
    /// width of the page before.
    ///
    /// The early stop was itself a workaround. Walking to the root once made
    /// the Code panel's width drift 41 → 27 across keystrokes — but the drift
    /// came from GeometryReader content measured at whatever size its last
    /// rebuild had left, not from invalidating too much. With readers no
    /// longer measured that way, re-measuring an ancestor gives the same
    /// answer every time.
    func invalidateMeasurementCache(from node: AttributeNode) {
        var current: AttributeNode? = node
        while let n = current {
            n.cachedWidth = nil
            n.cachedHeight = nil
            n.cachedHeightWidth = nil
            current = n.parent
        }
    }

    /// Forgets the sizes cached beneath `node`, which were measured in an
    /// environment it no longer sets.
    private func invalidateMeasurementCache(below node: AttributeNode) {
        for child in node.children {
            child.cachedWidth = nil
            child.cachedHeight = nil
            child.cachedHeightWidth = nil
            invalidateMeasurementCache(below: child)
        }
    }

    /// Re-run the bodies under `node` whose environment reads no longer match
    /// the environment they now sit in, and none of the others.
    ///
    /// `environment` is the one `node` sits in; what each descendant sits in
    /// is worked out going down, through the same modifiers the walk would
    /// have applied. Those are unchanged — a skipped body's subtree is what
    /// it built last time — but they are applied rather than assumed, since a
    /// `transformEnvironment` makes the value a reader sees differ from the
    /// value at the skipped view. A re-run body updates its own subtree, so
    /// the search stops there.
    private func refreshEnvironmentReaders(below node: AttributeNode, in environment: EnvironmentValues) {
        guard node._readsEnvironmentBelow != false else { return }
        var inner = environment
        node.applyEnvironment(to: &inner)
        for child in node.children {
            // A renderer may read any of the environment, through its
            // context, and records none of it: it draws again.
            if let raster = child.canvasRaster {
                raster.needsRender = true
                continue
            }
            if case .viewBody = child.kind, let replay = child.bodyReplay,
               child.environmentReadsDiffer(from: inner) {
                GraphContext.$currentEnvironment.withValue(inner) {
                    replay(self, child)
                }
                continue
            }
            refreshEnvironmentReaders(below: child, in: inner)
        }
    }

    /// True iff any **composite** descendant of `node` has `isDirty
    /// == true`. Used by the skip-condition in `updateNode` to ensure
    /// we don't skip a body re-evaluation when an inner composite
    /// (wrapped in EquatableTerminalView, for example) has had
    /// observed state mutate.
    ///
    /// Only composite (`.viewBody`) nodes carry a meaningful "observed
    /// state changed" signal. Primitives and modifiers default to
    /// `isDirty = true` at construction (needs-first-render) and are
    /// only cleared on the update path. They must NOT count as dirty
    /// for the purposes of this check, or the short-circuit can never
    /// fire on a freshly-built subtree.
    private func subtreeIsDirty(_ node: AttributeNode) -> Bool {
        for child in node.children {
            if case .viewBody = child.kind, child.isDirty { return true }
            if subtreeIsDirty(child) { return true }
        }
        return false
    }

    /// Mirror-based field-wise compare — the automatic path into the
    /// composite-view skip-condition.
    ///
    /// SwiftUI parity contract (WWDC21 *Demystify SwiftUI*):
    ///   "SwiftUI will keep around a copy of the value to perform a
    ///    comparison and know if the view has changed. But after that,
    ///    the value is destroyed."
    ///
    /// This is automatic — `.equatable()` is the *fast path*, not the
    /// only path. Walks `Mirror.children` field by field; any field
    /// pair we cannot prove equal returns false (the body re-runs).
    ///
    /// Parity ceiling — closures (`() -> Void`) and reference types
    /// without `Equatable` defeat the compare. Use `.equatable()` with a
    /// custom equality implementation when the view can define which
    /// changes require its body to run again.
    static func reflectiveEqual(_ lhs: Any, _ rhs: Any) -> Bool {
        // Different concrete types — never equal.
        guard type(of: lhs) == type(of: rhs) else { return false }
        return _reflectiveValueEqual(lhs, rhs)
    }

    private static func _reflectiveValueEqual(_ a: Any, _ b: Any) -> Bool {
        // Equatable fast path — value types AND classes that conform.
        // (`@Observable` classes do NOT auto-conform; storing one as a
        // view field defeats the compare here — falls through to the
        // class-reference branch below.)
        if let lhsEq = a as? any Equatable {
            return _isEqualByWitness(lhsEq, b)
        }

        // A view's `@TerminalState` and `@TerminalEnvironment` say nothing
        // about whether its body would draw differently: the value it reads
        // is the node's, and the body tracks what it reads. Each new view
        // value holds its own location for them, which would otherwise
        // count as a difference every update.
        if a is any GraphBoundProperty {
            return true
        }

        // Reference type WITHOUT Equatable conformance — e.g. an
        // `@Observable` model class held by the view. We cannot prove
        // value equality without comparing every observed property,
        // and observed-state mutation already routes through the
        // per-node `onChange` tracker, not through this compare. To
        // stay correct, return false so the body re-runs and
        // `withObservationTracking` re-arms its tracker on the fresh
        // property reads. This is conservative but matches SwiftUI's
        // behaviour: reference semantics defeat the value-diff path;
        // mitigation is `.equatable()` with a user-supplied `==`
        // (the documented parity ceiling).
        if type(of: a) is AnyClass {
            return false
        }

        // Closures present no Equatable witness and Mirror exposes them
        // as zero-child leaves. We cannot decide equality → say no.
        let lm = Mirror(reflecting: a)
        let rm = Mirror(reflecting: b)
        let lhsKids = Array(lm.children)
        let rhsKids = Array(rm.children)
        guard lhsKids.count == rhsKids.count else { return false }

        // No children + no Equatable witness — two cases:
        //   (a) zero-field struct (e.g. `struct V: TerminalView { var
        //       body: ... }`) — no fields means no possible difference,
        //       always equal.
        //   (b) opaque value (closure, function reference) — Mirror
        //       reports zero children but Equatable witness was already
        //       absent. We can't tell (a) and (b) apart structurally,
        //       so we look at displayStyle: structs/classes report a
        //       displayStyle, primitives like closures don't.
        if lhsKids.isEmpty {
            switch lm.displayStyle {
            case .struct, .tuple:
                return true   // zero-field aggregate — guaranteed equal
            default:
                return false  // closure / opaque / class without == → parity ceiling
            }
        }

        for (lc, rc) in zip(lhsKids, rhsKids) {
            guard lc.label == rc.label else { return false }
            if !_reflectiveValueEqual(lc.value, rc.value) { return false }
        }
        return true
    }

    /// Whether an environment value is the one a body read.
    ///
    /// Nearly always it is the very value, copied: the environment is
    /// rebuilt each frame from the same stored values, and a copy of a value
    /// is its bytes — inline fields, and the references to whatever it keeps
    /// out of line. Identical bytes settle it in a fraction of a microsecond,
    /// where comparing a theme field by field costs tens of microseconds —
    /// more than re-running the body it would spare, and it is asked once
    /// per reader. Bytes that differ prove nothing (a string rebuilt with the
    /// same characters, a padding byte), so those go to the compare inputs
    /// get, ``reflectiveEqual(_:_:)``.
    ///
    /// One consequence: a reference is the same value while it points at the
    /// same object, as in SwiftUI. What an observable object holds is tracked
    /// by observation, not here.
    static func sameEnvironmentValue<Value>(_ current: Value, _ read: Value) -> Bool {
        identicalBytes(current, read) || reflectiveEqual(current, read)
    }

    /// Compares the concrete values, not their containers: a value held as
    /// `any Theme` too large for the existential's inline buffer lives in a
    /// box, and the buffer words the box pointer leaves unused are not
    /// copied, so two containers for one value differ in bytes. Opening the
    /// value itself is not enough when `Value` is that existential — erasing
    /// it to `Any` wraps the container rather than what is in it — so the
    /// dynamic type is opened and both values are cast out to it.
    private static func identicalBytes<Value>(_ lhs: Value, _ rhs: Value) -> Bool {
        func compare<Concrete>(_: Concrete.Type) -> Bool {
            guard var lhs = lhs as? Concrete, var rhs = rhs as? Concrete else { return false }
            return withUnsafeBytes(of: &lhs) { lhsBytes in
                withUnsafeBytes(of: &rhs) { rhsBytes in
                    guard let lhsBase = lhsBytes.baseAddress, let rhsBase = rhsBytes.baseAddress else {
                        return true
                    }
                    return memcmp(lhsBase, rhsBase, lhsBytes.count) == 0
                }
            }
        }
        return _openExistential(type(of: lhs as Any), do: compare)
    }

    /// Open the existential to call `==` on a value whose static type
    /// is hidden behind `any Equatable`.
    private static func _isEqualByWitness<E: Equatable>(_ lhs: E, _ rhs: Any) -> Bool {
        guard let typed = rhs as? E else { return false }
        return lhs == typed
    }

    /// Walk a subtree about to be detached and invoke any captured
    /// `onDisappearAction` closures bottom-up. Mirrors SwiftUI's contract:
    /// inner views see disappear before their containers do.
    func fireDisappear(on node: AttributeNode) {
        for child in node.children {
            fireDisappear(on: child)
        }
        node.isRetired = true
        // Work a view started belongs to that view: when it leaves the tree
        // the task goes with it, or a screen the user navigated away from
        // keeps polling and keeps waking the render loop.
        if let running = node.lifecycleTask {
            running.cancel()
            node.lifecycleTask = nil
            node.lifecycleTaskID = nil
        }
        if let action = node.onDisappearAction {
            action()
            // Null out so a subsequent re-attach (e.g. modal toggled back
            // on) doesn't double-fire from the stale capture.
            node.onDisappearAction = nil
        }
    }

    /// Swap `parent.children[index]` for a newly built subtree, tearing the
    /// old one down first.
    ///
    /// `build` is a closure because building is not inert: it runs the new
    /// subtree's `onAppear` and starts its tasks, and the outgoing subtree's
    /// `onDisappear` must come first, as when an `if` switches branch.
    func replaceChild(at index: Int, of parent: AttributeNode, with build: () -> AttributeNode) {
        fireDisappear(on: parent.children[index])
        let fresh = build()
        fresh.parent = parent
        parent.children[index] = fresh
        invalidateMeasurementCache(from: parent)
    }

    /// Check if an existing node is structurally compatible with a new view.
    /// Returns false if the node kind doesn't match (e.g., text node receiving layout view).
    private func canUpdateInPlace(_ node: AttributeNode, from view: Any) -> Bool {
        guard let tv = view as? any TerminalView else { return false }
        return canUpdateInPlaceTyped(node, from: tv)
    }

    private func canUpdateInPlaceTyped<V: TerminalView>(_ node: AttributeNode, from view: V) -> Bool {
        // Leaves — `updatePrimitive` knows which leaf takes which view.
        if view is any _GraphLeaf { return node.kind.isPrimitive }
        // Layouts — check kind matches
        if view is any _GraphVStack { return node.kind.isLayout(.vstack) }
        if view is any _GraphHStack { return node.kind.isLayout(.hstack) }
        if view is any _GraphZStack { return node.kind.isLayout(.zstack) }
        if let scroll = view as? any _GraphScrollView {
            return node.kind.isLayout(.scroll(scroll.scrollAxes))
        }
        // A split matches on its root's axis; one collapsed to a single
        // pane has no split around it, and matches as that pane does.
        if let split = view as? any _GraphSplitView {
            return canUpdateInPlaceTyped(node, from: SplitRoot(state: split.state))
        }
        if let split = view as? SplitTree {
            switch split.root {
            case .split(let axis, _, _): return node.kind.isLayout(.split(axis))
            case .leaf(let pane, _): return canUpdateInPlace(node, from: pane)
            }
        }
        // Modifiers, conditionals, forEach — check structural kind
        if view is any _GraphModified { return node.kind.isModifier }
        if view is any _GraphConditional { return node.kind.isViewBody } // conditionals are viewBody("Conditional") nodes
        if view is any _GraphForEach { return node.kind.isLayout(.vstack) } // ForEach builds as vstack
        if view is any _TupleViewProtocol { return node.kind.isLayout(.vstack) } // TupleView builds as vstack
        // Composite views — must match BOTH viewBody kind AND the
        // exact composite type. Without the type check, swapping one
        // composite for another (e.g. TabView's `_TabContentRelay`
        // changing tab) reuses the previous composite's child subtree
        // because both are "viewBody" — leaving stale rows from the
        // outgoing tab in the incoming tab's render.
        if !(V.Body.self == Never.self) {
            guard node.kind.isViewBody else { return false }
            // First-time construction (no cached input) — types match
            // by definition because the node was just built.
            guard let cached = node.lastInputView else { return true }
            return type(of: cached) == V.self
        }
        return true // default: allow update
    }

    /// Type-erased update — opens the existential to call the generic version.
    /// True for a value that is no view, which changes nothing.
    func updateAnyView(_ node: AttributeNode, from view: Any) -> Bool {
        guard let view = view as? any TerminalView else { return true }
        return updateNode(node, from: view)
    }

    // MARK: - Initial Construction (first frame only)

    func constructNode<V: TerminalView>(for view: V, id: NodeID) -> AttributeNode {
        if let node = constructPrimitive(for: view, id: id) {
            return node
        }
        if let vstack = view as? any _GraphVStack {
            return constructVStack(vstack, id: id)
        }
        if let hstack = view as? any _GraphHStack {
            return constructHStack(hstack, id: id)
        }
        if let zstack = view as? any _GraphZStack {
            return constructZStack(zstack, id: id)
        }
        if let modified = view as? any _GraphModified {
            return constructModifier(modified, id: id)
        }
        if let cond = view as? any _GraphConditional {
            return cond.constructConditionalNode(id: id, graph: self)
        }
        if let forEach = view as? any _GraphForEach {
            return forEach.constructForEachNode(id: id, graph: self)
        }
        if let scroll = view as? any _GraphScrollView {
            return constructScrollView(scroll, id: id)
        }
        if let split = view as? any _GraphSplitView {
            return constructComposite(SplitRoot(state: split.state), id: id)
        }
        if let split = view as? SplitTree {
            return constructSplitNode(split.root, id: id, state: split.state, path: [])
        }
        if let geom = view as? any _GraphGeometryReader {
            return constructGeometryReader(geom, id: id)
        }
        if let rowWindow = view as? any _GraphRowWindow {
            return constructRowWindow(rowWindow, id: id)
        }
        return constructComposite(view, id: id)
    }

    /// GeometryReader is built as a bare `viewBody` node carrying the
    /// content rebuilder closure. At graph-build time we construct a
    /// placeholder subtree with the root proposed size so measurements can
    /// proceed; the renderer calls `geometryRebuilder` each frame with the
    /// real rect and rebuilds children from scratch. This keeps descendants'
    /// view of `Size` in sync with the actual allocated region rather than
    /// the root terminal size.
    func constructGeometryReader(_ geom: any _GraphGeometryReader, id: NodeID) -> AttributeNode {
        let info = ViewBodyInfo(viewTypeName: geom.sizing == .width ? "WidthReader" : "GeometryReader")
        let node = AttributeNode(id: id, kind: .viewBody(info))
        node.readerSizing = geom.sizing
        let childID = id.appending(.index(0))
        node.geometryRebuilder = makeGeometryRebuilder(geom, childID: childID)

        // Seed with an initial subtree using whatever proposed size is
        // current — allows first-pass measurement without a render. The
        // subtree is replaced on every render via `geometryRebuilder`.
        let termSize = GraphContext.currentEnvironment?.terminalSize ?? .default
        let seedSize = GraphContext.currentProposedSize
            ?? Size(width: termSize.cols, height: termSize.rows)
        let seed = readerContent(geom, for: seedSize, in: node)
        let childNode = constructAnyView(seed, id: childID)
        childNode.parent = node
        node.children.append(childNode)
        node._readerBuild = (width: seedSize.width, generation: updateGeneration)
        return node
    }

    /// Runs a reader's closure for `size`, watching what it reads unless it
    /// is watched for that size already; see ``ReaderWatch``.
    private func readerContent(_ geom: any _GraphGeometryReader, for size: Size,
                               in node: AttributeNode) -> any TerminalView {
        var watch = node.readerWatch ?? ReaderWatch(lastSize: size)
        watch.lastSize = size
        let isUnwatched = watch.begin(geom.sizing == .width ? Size(width: size.width, height: 0) : size)
        node.readerWatch = watch
        return isUnwatched ? trackingRow(of: node) { geom.rebuild(with: size) } : geom.rebuild(with: size)
    }

    /// The closure a reader node rebuilds its content with, for whichever
    /// size a pass settles on.
    ///
    /// It captures the graph so the renderer can rebuild without going
    /// through `GraphContext.currentGraph`, which is only scoped during
    /// `graph.update`, not during render. The existing child is updated in
    /// place, so identity — NodeID, state slots, focus registrations,
    /// lifecycle bookkeeping — survives across rebuilds; construction is the
    /// fallback for a node with no child yet.
    ///
    /// A `WidthReader` skips the rebuild when it already holds a build for
    /// this width from this update and this closure: its content is a
    /// function of the closure and the width alone, and an update or a drain
    /// that hands the node a new closure forgets the build. That is what
    /// lets measurement build it for the width it asks about without paying
    /// again in layout and render. A `GeometryReader` rebuilds every time, as
    /// it always has.
    func makeGeometryRebuilder(_ geom: any _GraphGeometryReader,
                               childID: NodeID) -> (Size, AttributeNode) -> Void {
        weak let weakSelf: AttributeGraph? = self
        let sizing = geom.sizing
        return { size, parent in
            guard let graph = weakSelf else { return }
            if sizing == .width, let built = parent._readerBuild,
               built.width == size.width, built.generation == graph.updateGeneration {
                return
            }
            // Measurement and layout rebuild a reader outside the walk that
            // applied the modifiers above it, so its content is built in the
            // environment those modifiers resolve to, not whatever the caller
            // happens to have bound.
            GraphContext.$currentEnvironment.withValue(graph.environment(at: parent)) {
                let view = graph.readerContent(geom, for: size, in: parent)
                if !parent.children.isEmpty {
                    graph.updateChild(at: 0, of: parent, from: view)
                } else {
                    let fresh = graph.constructAnyTerminalView(view, id: childID)
                    fresh.parent = parent
                    parent.children = [fresh]
                }
            }
            parent._readerBuild = (width: size.width, generation: graph.updateGeneration)
        }
    }

    /// A list's window is a bare `viewBody` node, as a reader is, whose
    /// rows are built by whichever pass knows the width: the list counts its
    /// rows in lines, and a row's lines depend on how wide it is. Seeded at
    /// the proposed size, so a measurement before any layout has rows to ask.
    func constructRowWindow(_ window: any _GraphRowWindow, id: NodeID) -> AttributeNode {
        let node = AttributeNode(id: id, kind: .viewBody(ViewBodyInfo(viewTypeName: "List")))
        installRowWindow(window, on: node)
        let termSize = GraphContext.currentEnvironment?.terminalSize ?? .default
        let seedSize = GraphContext.currentProposedSize
            ?? Size(width: termSize.cols, height: termSize.rows)
        buildRowWindow(window, in: node, width: seedSize.width,
                       lines: window.declaredLines ?? seedSize.height)
        // Built before any pass knows the list's size, so the frame's passes
        // need not hold what it kept: a row only the seed asked about leaves
        // in the frame it came in, not the next.
        node._rowWindowBuild?.frame = nil
        node._readerBuild = (width: seedSize.width, generation: updateGeneration)
        return node
    }

    /// Gives a window node the rebuilder for its kind of list.
    ///
    /// A size-driven list is a `GeometryReader` in all but its rows: told its
    /// size on both axes, flexible in a stack, claiming nothing when
    /// measured. A list with a `visibleCount` states its height and is as
    /// wide as its rows, so it takes no flexibility — its rebuilder is one
    /// the flex rules do not see — and is built for each width a pass asks
    /// about, once per width per update, as a `WidthReader` is.
    func installRowWindow(_ window: any _GraphRowWindow, on node: AttributeNode) {
        weak let weakSelf: AttributeGraph? = self
        guard let declared = window.declaredLines else {
            node.readerSizing = .proposal
            node.rowWindowRebuilder = nil
            node.geometryRebuilder = { size, parent in
                guard let graph = weakSelf else { return }
                GraphContext.$currentEnvironment.withValue(graph.environment(at: parent)) {
                    graph.buildRowWindow(window, in: parent, width: size.width, lines: size.height)
                }
            }
            return
        }
        node.readerSizing = nil
        node.geometryRebuilder = nil
        // The fresh closures may hold other rows: forget the old ones'
        // build, which a drain, bringing no new update generation, would
        // otherwise keep, as a reader's.
        node._readerBuild = nil
        weak let weakNode: AttributeNode? = node
        node.rowWindowRebuilder = { width in
            guard let graph = weakSelf, let node = weakNode else { return }
            if let built = node._readerBuild, built.width == width,
               built.generation == graph.updateGeneration {
                return
            }
            GraphContext.$currentEnvironment.withValue(graph.environment(at: node)) {
                graph.buildRowWindow(window, in: node, width: width, lines: declared)
            }
            node._readerBuild = (width: width, generation: graph.updateGeneration)
        }
    }

    /// Builds a list's rows for `width`, choosing which by their heights
    /// there.
    ///
    /// The rows are measured as the nodes the list draws, built in the
    /// list's own shape, so each keeps its identity by element id whether it
    /// was put in to be measured or to be drawn. The rows the window drew
    /// last go in first and are measured; the walk then asks for heights,
    /// and any row it asks about that is not there yet is added and measured
    /// before it walks again. A list scrolled or followed by one row adds
    /// one; an unchanged one adds none and is built once, as a reader is.
    /// The walk only ever asks about the rows around the window, so a list
    /// of any length measures O(lines) rows.
    ///
    /// The rows that go in first are found where they are now, by the keys
    /// their `ForEach` holds them by (`heldRows`): rows inserted above them,
    /// or a tree node opening there, move them, and found where they had
    /// been the list would hold other rows in their place, dropping the
    /// rows it held to build them again. Within a frame, the rows do not
    /// change, so a later pass finds them where the earlier one left them.
    ///
    /// The rows kept are the window's, and the row on either side of it the
    /// walk asked about — the one that did not fit below it, and at the end
    /// of the list the one above it. The next frame's walk asks about those
    /// again; kept, they are not rebuilt and dropped every frame.
    ///
    /// A row dropped leaves the tree, and its `onDisappear` runs. A list in a
    /// stack is laid out more than once a frame, at the stack's height and
    /// then at its own slot, and a pass at the smaller would drop rows the
    /// larger kept, which the next frame's larger pass builds again: they
    /// would appear and disappear every frame. So no pass drops a row an
    /// earlier pass of its frame kept; it holds it undrawn instead, and the
    /// next frame's passes decide afresh.
    func buildRowWindow(_ window: any _GraphRowWindow, in node: AttributeNode, width: Int, lines: Int) {
        let width = max(1, width)
        let lines = max(1, lines)
        let total = window.rowCount
        var heights: [Int: Int] = [:]
        var placed: (window: RowWindow, rows: [Int])?

        func place(_ shape: RowWindow, rows: [Int]) {
            let view = window.content(for: shape, rows: rows)
            if !node.children.isEmpty {
                updateAnyChild(at: 0, of: node, from: view)
            } else {
                let fresh = constructAnyTerminalView(view, id: node.id.appending(.index(0)))
                fresh.parent = node
                node.children = [fresh]
            }
            placed = (shape, rows)
            let rowNodes = Self.rowNodes(in: node)
            for (index, row) in rows.enumerated() where heights[row] == nil {
                // A list whose shape is not the one this reads would leave the
                // walk asking for the same row forever; a line apiece ends it.
                heights[row] = index < rowNodes.count
                    ? GraphMeasurer.naturalHeight(rowNodes[index], proposedWidth: width)
                    : 1
            }
        }

        let earlier = node._rowWindowBuild
        if let earlier {
            let rows = earlier.frame == frame
                ? earlier.rows.filter { $0 < total }
                : heldRows(of: window, in: node, heldAt: earlier.rows)
            if !rows.isEmpty { place(earlier.window, rows: rows) }
        }
        var chosen: RowWindow
        var asked: [Int] = []
        while true {
            var missing: [Int] = []
            asked.removeAll(keepingCapacity: true)
            // A row not measured yet is guessed as tall as the tallest that
            // is — or as the whole window before any is — so the walk asks
            // for no more rows than it will need: every row it asks about is
            // built, and one built only to be dropped has appeared for nothing.
            let guess = heights.values.max() ?? lines
            chosen = window.window(lines: lines) { row in
                asked.append(row)
                if let height = heights[row] { return height }
                missing.append(row)
                return guess
            }
            guard !missing.isEmpty else { break }
            place(chosen, rows: Set(placed?.rows ?? []).union(missing).sorted())
        }

        let drawn = chosen.offset..<(chosen.offset + chosen.shown)
        var keeping = Set(asked).filter { $0 >= chosen.offset - 1 && $0 <= drawn.upperBound }
            .union(drawn)
        if let earlier, earlier.frame == frame {
            keeping.formUnion(earlier.rows.lazy.filter { $0 < total })
        }
        let kept = keeping.sorted()
        if placed?.window != chosen || placed?.rows != kept {
            place(chosen, rows: kept)
        }
        let rowNodes = Self.rowNodes(in: node)
        for (index, row) in kept.enumerated() where index < rowNodes.count {
            let rowNode = rowNodes[index]
            let rowLines: Int? = drawn.contains(row) ? (row == chosen.offset ? chosen.cut : nil) : 0
            if rowNode._rowWindowLines != rowLines {
                rowNode._rowWindowLines = rowLines
                invalidateMeasurementCache(from: rowNode)
            }
        }
        node._rowWindowBuild = (chosen, kept, frame)
        windowCommits[ObjectIdentifier(node)] = window.commit(for: chosen)
    }

    /// Where the rows a window held at `earlier`, in an earlier frame, are
    /// among its rows now, found by the keys its `ForEach` holds them by.
    ///
    /// Keys that do not pair one to one with `earlier` mean a list whose
    /// shape `rowNodes(in:)` does not read; its rows are seeded where they
    /// were, as they were before rows were found by key.
    private func heldRows(of window: any _GraphRowWindow, in node: AttributeNode,
                          heldAt earlier: [Int]) -> [Int] {
        let rowNodes = Self.rowNodes(in: node)
        var keys: [AnyHashable] = []
        keys.reserveCapacity(rowNodes.count)
        for rowNode in rowNodes {
            guard case .explicit(let key)? = rowNode.id.path.last else { break }
            keys.append(key)
        }
        guard keys.count == earlier.count else {
            let total = window.rowCount
            return earlier.filter { $0 < total }
        }
        return window.rows(holding: keys, heldAt: earlier)
    }

    /// The row nodes of a list's window, in the order its `ForEach` holds
    /// them: below the modifiers the list puts on its stack, the stack's one
    /// structural child.
    static func rowNodes(in window: AttributeNode) -> [AttributeNode] {
        var node = window.children.first
        while let current = node {
            switch current.kind {
            case .modifier:
                node = current.children.first
            case .layout(let info) where info.kind == .vstack && !info.isStructural:
                return current.children.first(where: GraphRenderer.isStructuralLayout)?.children ?? []
            default:
                return []
            }
        }
        return []
    }

    /// Applies what the windows drawn last frame changed in their lists'
    /// state. Each write checks the value is still the one its window read,
    /// so a wheel or a key that moved the list since is not undone.
    private func commitWindows() {
        guard !windowCommits.isEmpty else { return }
        let commits = windowCommits
        windowCommits.removeAll(keepingCapacity: true)
        for (_, commit) in commits { commit() }
    }

    func constructPrimitive<V: TerminalView>(for view: V, id: NodeID) -> AttributeNode? {
        if let text = view as? Text {
            return AttributeNode(id: id, kind: .primitive(.text(text.spans)))
        }
        if let spacer = view as? Spacer {
            let node = AttributeNode(id: id, kind: .primitive(.spacer))
            node.spacerMinLength = spacer.minLength
            return node
        }
        if let bar = view as? ProgressBar {
            return AttributeNode(id: id, kind: .primitive(
                .progressBar(value: bar.value, label: bar.label, filled: bar.filled, empty: bar.empty)
            ))
        }
        if let spinner = view as? Spinner {
            return AttributeNode(id: id, kind: .primitive(.spinner(frame: spinner.frame, style: spinner.style)))
        }
        if view is Divider {
            return AttributeNode(id: id, kind: .primitive(.divider))
        }
        if view is EmptyView {
            return AttributeNode(id: id, kind: .primitive(.empty))
        }
        if let bufferView = view as? BufferView {
            return AttributeNode(id: id, kind: .primitive(.cellBuffer(bufferView.buffer)))
        }
        if let canvas = view as? Canvas {
            let node = AttributeNode(id: id, kind: .primitive(.empty))
            node.canvas = canvas
            node.canvasRaster = CanvasRaster(inbox: invalidations)
            return node
        }
        return nil
    }

    private static func layoutInfo(of vstack: any _GraphVStack) -> LayoutInfo {
        LayoutInfo(kind: .vstack, isStructural: vstack.isStructuralVStack,
                   spacing: vstack.layoutSpacing, alignment: vstack.layoutAlignment)
    }

    private static func layoutInfo(of hstack: any _GraphHStack) -> LayoutInfo {
        LayoutInfo(kind: .hstack, spacing: hstack.layoutSpacing, alignment: hstack.layoutAlignment)
    }

    private static func layoutInfo(of zstack: any _GraphZStack) -> LayoutInfo {
        LayoutInfo(kind: .zstack, alignment: zstack.layoutAlignment)
    }

    func constructVStack(_ vstack: any _GraphVStack, id: NodeID) -> AttributeNode {
        let node = AttributeNode(id: id, kind: .layout(Self.layoutInfo(of: vstack)))
        let children = vstack.graphChildren()
        for (i, child) in children.enumerated() {
            let childID = id.appending(.index(i))
            let childNode = constructAnyView(child, id: childID)
            childNode.parent = node
            node.children.append(childNode)
        }
        return node
    }

    func constructHStack(_ hstack: any _GraphHStack, id: NodeID) -> AttributeNode {
        let node = AttributeNode(id: id, kind: .layout(Self.layoutInfo(of: hstack)))
        let children = hstack.graphChildren()
        for (i, child) in children.enumerated() {
            let childID = id.appending(.index(i))
            let childNode = constructAnyView(child, id: childID)
            childNode.parent = node
            node.children.append(childNode)
        }
        return node
    }

    func constructZStack(_ zstack: any _GraphZStack, id: NodeID) -> AttributeNode {
        let node = AttributeNode(id: id, kind: .layout(Self.layoutInfo(of: zstack)))
        let children = zstack.graphChildren()
        for (i, child) in children.enumerated() {
            let childID = id.appending(.index(i))
            let childNode = constructAnyView(child, id: childID)
            childNode.parent = node
            node.children.append(childNode)
        }
        return node
    }

    /// Build the AttributeNode subtree for a `SplitView`'s current
    /// `SplitState.root`. Recursively walks the value-typed `SplitNode`
    /// tree, mapping each `.split(axis:, children:, ratios:)` to a
    /// `LayoutKind.split(axis)` node carrying the per-child ratios on
    /// `node.splitRatios`. Leaves construct as their underlying view.
    ///
    /// Reassigning `root` re-enters via `updateSplitChildren`.
    /// `path` is the child indices from the state's root to `tree`.
    private func constructSplitNode(_ tree: SplitNode, id: NodeID, state: SplitState,
                                    path: [Int]) -> AttributeNode {
        switch tree {
        case .leaf(let view, _):
            // The marker is for serialisation only; the graph identifies nodes
            // by their NodeID path.
            return constructAnyView(view, id: id)

        case .split(let axis, let children, let ratios):
            let node = AttributeNode(id: id, kind: .layout(LayoutInfo(kind: .split(axis))))
            node.splitRatios = ratios
            Self.stampResize(node, state: state, path: path)
            node.children = constructSplitChildren(of: node, from: children, state: state, path: path)
            return node
        }
    }

    private func constructSplitChildren(of node: AttributeNode, from children: [SplitNode],
                                        state: SplitState, path: [Int]) -> [AttributeNode] {
        children.enumerated().map { i, child in
            let childNode = constructSplitNode(child, id: node.id.appending(.index(i)), state: state,
                                               path: path + [i])
            childNode.parent = node
            return childNode
        }
    }

    /// Lets a dragged divider write the split's new ratios into `state`.
    private static func stampResize(_ node: AttributeNode, state: SplitState, path: [Int]) {
        node._resizeSplit = { [weak state] ratios in
            guard let state else { return }
            state.root = state.root.settingRatios(ratios, at: path[...])
        }
    }

    /// Reconcile a SplitView's nodes with a (possibly mutated) `SplitNode`
    /// tree, by position, as `updateLayoutChildren` does a stack's: a pane
    /// whose view can update in place keeps its node, and with it its
    /// `@TerminalState` and focus; a nested split of the same axis is
    /// reconciled in turn. Rebuilt from nothing on every update, a pane's
    /// state reset whenever anything above the split drew again, and
    /// resizing — which assigns new ratios — reset every pane. A split
    /// whose child count changed is rebuilt: SplitNode carries no stable
    /// identifiers to diff by.
    private func updateSplitChildren(_ node: AttributeNode, from children: [SplitNode], ratios: [Double],
                                     state: SplitState, path: [Int]) {
        Self.stampResize(node, state: state, path: path)
        if node.splitRatios != ratios {
            node.splitRatios = ratios
            invalidateMeasurementCache(from: node)
        }
        guard node.children.count == children.count else {
            for old in node.children {
                fireDisappear(on: old)
            }
            node.children = constructSplitChildren(of: node, from: children, state: state, path: path)
            invalidateMeasurementCache(from: node)
            return
        }
        for (i, child) in children.enumerated() {
            let existing = node.children[i]
            switch child {
            case .split(let childAxis, let grandchildren, let childRatios)
                where existing.kind.isLayout(.split(childAxis)):
                updateSplitChildren(existing, from: grandchildren, ratios: childRatios,
                                    state: state, path: path + [i])
            case .leaf(let view, _) where canUpdateInPlace(existing, from: view) && updateAnyView(existing, from: view):
                break
            default:
                replaceChild(at: i, of: node) {
                    constructSplitNode(child, id: existing.id, state: state, path: path + [i])
                }
            }
        }
    }

    func constructScrollView(_ scroll: any _GraphScrollView, id: NodeID) -> AttributeNode {
        let node = AttributeNode(id: id, kind: .layout(LayoutInfo(kind: .scroll(scroll.scrollAxes))))
        node.scrollShowsIndicators = scroll.showsIndicators
        let childID = id.appending(.index(0))
        let childNode = constructAnyView(scroll.graphChild(), id: childID)
        childNode.parent = node
        node.children.append(childNode)
        // Implicit ScrollView focus from the first attempt was
        // reverted: the "focusable descendant?" check only looked at the
        // ScrollView's own subtree, so a sibling focusable (e.g. Storybook's
        // sidebar hint line BELOW the ScrollView) didn't prevent the
        // ScrollView from claiming Tab. That broke sidebar navigation.
        // Proper keyboard scroll affordance will ship as an explicit
        // modifier in a follow-up — see `scripts/storybook_walk.py` for
        // the harness that caught the regression.
        return node
    }

    /// The path step a modifier's base view (child 0) is minted under.
    ///
    /// `.id` puts its value in the path, so the view's identity — its
    /// `@TerminalState`, focus, hover, lifecycle — follows the value: a new
    /// value is a new view. The `.id` node itself keeps its structural place,
    /// where scroll targeting looks for it.
    static func baseChildComponent(of effect: ModifierEffect) -> PathComponent {
        if case .explicitID(let id) = effect { return .explicit(id) }
        return .index(0)
    }

    func constructModifier(_ modified: any _GraphModified, id: NodeID) -> AttributeNode {
        let graphModifier = modified.graphEffect()
        let effect = graphModifier.effect
        let node = AttributeNode(id: id, kind: .modifier(effect))
        node.apply(graphModifier)

        // Mark focusable during construction so it's available before first render
        if case .focusable = effect {
            node.isFocusable = true
        }

        // environment modifier must apply BEFORE child construction
        // so descendants observe the new value when their bodies evaluate.
        // Previously this apply only ran at render time, by which point any
        // `@TerminalEnvironment(\.x)` reads in child bodies had already
        // resolved against the parent / default value (read-before-apply).
        // Push the mutation, build, then restore — descendants of any
        // sibling subtree are unaffected.
        let previousEnvironment = withEnvironmentApplied(of: node) {
            let childID = id.appending(Self.baseChildComponent(of: effect))
            let childNode = modified.constructChildNode(id: childID, graph: self)
            childNode.parent = node
            node.children.append(childNode)

            // Extra child for overlay/background/modal (child[1])
            if modified.hasExtraChild {
                let extraNode = modified.constructExtraChild(id: id.appending(.index(1)), graph: self)
                extraNode.parent = node
                node.children.append(extraNode)
            }
        }
        _ = previousEnvironment

        // Fire lifecycle on the modifier node itself (onAppear, onChange's
        // first probe, onDisappear's closure capture). Without this, an
        // onAppear attached at the root never fires until the *second*
        // frame because the construction path doesn't loop back through
        // updateChild.
        modified.fireLifecycle(on: node)

        return node
    }

    /// Run `body` with `GraphContext.currentEnvironment` carrying what `node`
    /// sets for its descendants (see ``AttributeNode/applyEnvironment(to:)``).
    /// Restores the previous env on return. Nodes that set nothing pass
    /// through unchanged. Returns the prior env so callers can pair it with a
    /// manual restore in non-scoped paths.
    @discardableResult
    func withEnvironmentApplied<T>(of node: AttributeNode, _ body: () -> T) -> EnvironmentValues? {
        guard node.setsEnvironment else {
            _ = body()
            return nil
        }
        let previous = GraphContext.currentEnvironment ?? EnvironmentValues()
        var mutated = previous
        node.applyEnvironment(to: &mutated)
        GraphContext.$currentEnvironment.withValue(mutated) {
            _ = body()
        }
        return previous
    }

    /// The environment `node`'s body is evaluated in: ``baseEnvironment`` with
    /// every environment modifier above `node` applied, outermost first.
    ///
    /// The root walk builds this as it descends. A body evaluated outside that
    /// walk — a drained body re-running after an observable changed, a reader
    /// rebuilt during layout — must ask for it, or it sees the frame's bare
    /// environment and draws with the default theme under an app that set one.
    func environment(at node: AttributeNode) -> EnvironmentValues {
        var env = baseEnvironment
        for ancestor in node.ancestors {
            ancestor.applyEnvironment(to: &env)
        }
        return env
    }

    /// The node keyboard focus was on when the graph was last told.
    private(set) var focusedID: NodeID?

    /// Tell the graph keyboard focus is now on `id`, so the bodies that read
    /// it — `isFocused` under the node that lost or gained it, `focusedID`
    /// anywhere — run again. Nothing else re-runs: a body that never asked
    /// cannot draw differently. Returns whether any body was invalidated.
    @discardableResult
    func focusMoved(to id: NodeID?) -> Bool {
        guard id != focusedID else { return false }
        let previous = focusedID
        focusedID = id
        guard let root else { return false }
        var invalidated = false
        invalidateFocusReaders(in: root, focusable: nil,
                               moved: [previous, id].compactMap { $0 },
                               invalidated: &invalidated)
        return invalidated
    }

    /// `focusable` is the nearest focusable node above `node` — the one whose
    /// focus `isFocused` reports to `node`'s body.
    private func invalidateFocusReaders(in node: AttributeNode, focusable: NodeID?,
                                        moved: [NodeID], invalidated: inout Bool) {
        if case .viewBody = node.kind, !node.environmentReads.isEmpty {
            let readsOwnFocus = node.environmentReads[\EnvironmentValues.isFocused] != nil
                && focusable.map(moved.contains) == true
            if readsOwnFocus || node.environmentReads[\EnvironmentValues.focusedID] != nil {
                invalidations.post(node)
                invalidated = true
            }
        }
        let below: NodeID?
        if case .modifier(.focusable) = node.kind { below = node.id } else { below = focusable }
        for child in node.children {
            invalidateFocusReaders(in: child, focusable: below, moved: moved, invalidated: &invalidated)
        }
    }

    func constructComposite<V: TerminalView>(_ view: V, id: NodeID) -> AttributeNode {
        guard !(V.Body.self == Never.self) else {
            return AttributeNode(id: id, kind: .primitive(.empty))
        }
        let info = ViewBodyInfo(viewTypeName: String(describing: V.self))
        let node = AttributeNode(id: id, kind: .viewBody(info))

        let body = trackedBody(of: view, for: node)

        let childID = id.appending(.index(0))
        let childNode = constructNode(for: body, id: childID)
        childNode.parent = node
        node.children.append(childNode)
        node.isDirty = false
        // Prime the user-Equatable wrapper cache on first build so the
        // second update can short-circuit when the wrapped value
        // hasn't changed.
        if let eq = view as? any _EquatableTerminalView {
            node.lastEquatableInput = eq
        }
        // Prime the reflective-compare cache for every composite,
        // mirroring SwiftUI's automatic value-diff.
        node.lastInputView = view
        return node
    }

    func constructAnyView(_ view: Any, id: NodeID) -> AttributeNode {
        if let tv = view as? any TerminalView {
            return constructAnyTerminalView(tv, id: id)
        }
        return AttributeNode(id: id, kind: .primitive(.empty))
    }

    func constructAnyTerminalView<V: TerminalView>(_ view: V, id: NodeID) -> AttributeNode {
        constructNode(for: view, id: id)
    }
}

// MARK: - Protocols for graph construction

/// A view built as a `.primitive` node, with nothing beneath it.
protocol _GraphLeaf {}

protocol _GraphVStack {
    func graphChildren() -> [Any]
    /// True for TupleView-style synthetic vstacks (result builder output).
    /// User-written `VStack` returns false — it's a real layout boundary.
    /// Defaulted so existing conformances (user VStack) don't need updates.
    var isStructuralVStack: Bool { get }
    /// The author's `spacing:` and `alignment:`. Defaulted so a synthetic
    /// stack — which nobody wrote and therefore asked nothing of — reports
    /// the neutral values.
    var layoutSpacing: Int { get }
    var layoutAlignment: Alignment { get }
}

extension _GraphVStack {
    var isStructuralVStack: Bool { false }
    var layoutSpacing: Int { 0 }
    var layoutAlignment: Alignment { .topLeading }
}

protocol _GraphHStack {
    func graphChildren() -> [Any]
    var layoutSpacing: Int { get }
    var layoutAlignment: Alignment { get }
}

extension _GraphHStack {
    var layoutSpacing: Int { 0 }
    var layoutAlignment: Alignment { .topLeading }
}

/// What a modifier makes of its node: the effect, and what the effect's
/// public payload has no room for.
struct GraphModifier {
    let effect: ModifierEffect
    /// Whether a `.foreground` gives way to a colour stated above it (see
    /// `ForegroundModifier.yieldsToStated`).
    var foregroundYieldsToStated = false
    /// Where a presented modal's content is drawn.
    var placement = PresentationPlacement.centered
    /// Closes the presentation: what a press outside a menu does, or
    /// choosing an item in it.
    var dismissal: (() -> Void)?
    /// What a modifier the public effects have no case for does.
    var carriedEffect: CarriedEffect?
}

/// What `.offset`, `.hidden`, `.fixedSize` and `.layoutPriority` do to the
/// place or size of the content they modify, and `.colorCycle` to its
/// colours.
///
/// Not a case of the public ``ModifierEffect``: an app switching over that
/// enum without a default would stop compiling at each new case. The node
/// of such a modifier is a `.modifier(.onKeyPress)` — the effect that
/// passes its content through untouched — carrying this beside it, as a
/// foreground carries `foregroundYieldsToStated`.
enum CarriedEffect: Equatable {
    /// `.offset(x:y:)` — the child is laid out and drawn moved by whole
    /// cells while the node keeps the slot its container gave it. The
    /// child draws outside every rect above it, which do not clip it.
    case offset(x: Int, y: Int)
    /// `.hidden()` — the child keeps its space in layout and measurement,
    /// and is not drawn: its subtree holds no rect, so no pointer lookup
    /// reaches it, and nothing in it takes focus.
    case hidden
    /// `.fixedSize(horizontal:vertical:)` — on each fixed axis the child
    /// is measured and laid out at its ideal size, from the node's
    /// top-leading corner, whatever the node was given; what runs past is
    /// drawn outside every rect above it, which do not clip it.
    case fixedSize(horizontal: Bool, vertical: Bool)
    /// `.layoutPriority(_:)` — the order in which the stack holding the
    /// view serves it when it cannot serve every child; no effect of its
    /// own on layout or drawing.
    case priority(Double)
    /// `.colorCycle(…)` — the child is drawn, and then its colours over it.
    case colorCycle(ColorCycle)

    /// How the debug tools name it.
    var name: String {
        switch self {
        case .offset: "offset"
        case .hidden: "hidden"
        case .fixedSize: "fixedSize"
        case .priority: "layoutPriority"
        case .colorCycle: "colorCycle"
        }
    }

    /// Its name and values on one line, as the hit-test report shows them.
    var summary: String { detail.isEmpty ? name : "\(name)(\(detail))" }

    /// Its values, as the debug tools show them.
    var detail: String {
        switch self {
        case .offset(let x, let y): "x=\(x) y=\(y)"
        case .hidden: ""
        case .fixedSize(let horizontal, let vertical): "horizontal=\(horizontal) vertical=\(vertical)"
        case .priority(let value): "\(value)"
        case .colorCycle(let cycle): "period=\(cycle.period) wavelength=\(cycle.wavelength)"
        }
    }
}

/// Where a presentation is drawn: a dialog centred over the dimmed screen,
/// an inspector along the trailing edge beside what it presents over, or a
/// menu at the cell it was opened from.
enum PresentationPlacement: Equatable {
    case centered
    case trailing
    case anchored(Point)
}

/// A view whose `@TerminalState` and `@TerminalEnvironment` wrappers are
/// another value's stored properties, not its own: a modifier with a body,
/// whose wrappers bind to the node its body runs at.
protocol _BoundPropertyHolder {
    var boundPropertyHolder: Any { get }
}

protocol _GraphModified {
    func graphEffect() -> GraphModifier
    func constructChildNode(id: NodeID, graph: AttributeGraph) -> AttributeNode
    /// False, as ``AttributeGraph/updateNode(_:from:)`` answers, when the
    /// child must be built again.
    func updateChild(_ child: AttributeNode, graph: AttributeGraph) -> Bool
    /// Whether the modifier has content of its own now: an overlay, a
    /// background view, or a modal that is presented.
    var hasExtraChild: Bool { get }
    /// Builds that content; called only when ``hasExtraChild`` is true.
    func constructExtraChild(id: NodeID, graph: AttributeGraph) -> AttributeNode
    func updateExtraChild(_ child: AttributeNode, graph: AttributeGraph) -> Bool
    /// Lifecycle hook fired against the modifier *node itself* (not its
    /// child). Called during initial construction and on each update so
    /// onAppear/onChange/onDisappear can read/write per-node lifecycle
    /// state (didAppear, lastObservedValue, onDisappearAction).
    func fireLifecycle(on node: AttributeNode)
}

protocol _GraphConditional {
    func constructConditionalNode(id: NodeID, graph: AttributeGraph) -> AttributeNode
    func updateConditionalNode(_ node: AttributeNode, graph: AttributeGraph)
}

/// ForEach constructs children from identifiable data
protocol _GraphZStack {
    func graphChildren() -> [Any]
    var layoutAlignment: Alignment { get }
}

extension _GraphZStack {
    var layoutAlignment: Alignment { .topLeading }
}

protocol _GraphForEach {
    func constructForEachNode(id: NodeID, graph: AttributeGraph) -> AttributeNode
    func updateForEachNode(_ node: AttributeNode, graph: AttributeGraph)
}

protocol _GraphScrollView {
    var scrollAxes: Axis.Set { get }
    var showsIndicators: Bool { get }
    func graphChild() -> Any
}

/// SplitView's graph hook: the graph builds a ``SplitRoot`` for its state.
protocol _GraphSplitView {
    var state: SplitState { get }
}

/// What the graph builds for a `SplitView`, whose public body is `Never`:
/// a body that reads the state's tree, so an assignment to it runs again.
struct SplitRoot: TerminalView {
    let state: SplitState
    var body: some TerminalView { SplitTree(root: state.root, state: state) }
}

/// A `SplitNode` tree the graph builds a matching tree of
/// `LayoutKind.split(...)` nodes for, each carrying the per-child ratios
/// that drive `Layout.placeSplit`.
struct SplitTree: TerminalView {
    let root: SplitNode
    let state: SplitState
    var body: Never { fatalError("SplitTree is a layout primitive — the graph builds it") }
}

/// Marks the size-reading views so the graph can detect them and install
/// their lazy rebuilder on the constructed node. `rebuild(with:)` is called
/// with the size a pass has settled on, NOT at graph-build time.
protocol _GraphGeometryReader {
    func rebuild(with size: Size) -> any TerminalView
    /// Which dimensions the content is built from.
    var sizing: ReaderSizing { get }
}

/// A list's window of rows, which the graph builds in the pass that knows
/// the list's width — see `AttributeGraph.buildRowWindow`.
///
/// `content(for:rows:)` must draw `VStack { ▲?; ForEach(rows); ▼? }` under
/// any modifiers: the graph finds the rows it measures as that `ForEach`'s.
protocol _GraphRowWindow {
    /// The lines a list given a `visibleCount` takes; nil for one sized by
    /// its container.
    var declaredLines: Int? { get }
    /// Rows in the list.
    var rowCount: Int { get }
    /// The window over rows `height` measures, for this frame's state.
    func window(lines: Int, height: (Int) -> Int) -> RowWindow
    /// The list drawn for `window`, its `ForEach` holding `rows` in order.
    func content(for window: RowWindow, rows: [Int]) -> any TerminalView
    /// Where the rows held at `earlier` last frame, by `keys` — the keys
    /// the `ForEach` held them by, in order — are among this frame's rows,
    /// ascending; a key no row holds now is left out.
    func rows(holding keys: [AnyHashable], heldAt earlier: [Int]) -> [Int]
    /// What drawing `window` changes in the list's state, or nil for
    /// nothing; applied before the next update.
    func commit(for window: RowWindow) -> (() -> Void)?
}

/// How a reader is sized — the contract that keeps every pass building the
/// same subtree for the same question.
public enum ReaderSizing: Sendable, Equatable {
    /// `GeometryReader`: told its size by its container on both axes, and
    /// claims nothing when measured. Its content may read either dimension,
    /// because neither is derived from the content.
    case proposal
    /// `WidthReader`: told its width, and as tall as its content is at that
    /// width. Its content reads the width only, so building it for a width
    /// always yields the same subtree whichever pass asks.
    case width
}

