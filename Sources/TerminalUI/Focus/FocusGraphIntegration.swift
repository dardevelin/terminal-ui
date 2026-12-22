/// Protocol for modifiers that need to register with the FocusEngine
/// during graph construction.
///
/// It stamps its handler on the **node**. The engine's tables are cleared and
/// rebuilt every frame; the node persists across a cached update where the
/// modifier does not run again, so the stamp is what
/// `FocusEngine.rebuildIndex` registers — or, under `.disabled()`, does not.
protocol _FocusGraphModifier {
    func stampHandler(on node: AttributeNode)
}

extension OnKeyPressModifier: _FocusGraphModifier {
    func stampHandler(on node: AttributeNode) {
        node._keyHandler = handler
    }
}

extension OnScrollWheelModifier: _FocusGraphModifier {
    func stampHandler(on node: AttributeNode) {
        node._wheelHandler = handler
    }
}

extension OnClickModifier: _FocusGraphModifier {
    func stampHandler(on node: AttributeNode) {
        node._clickHandler = handler
    }
}

extension TapGestureModifier: _FocusGraphModifier {
    func stampHandler(on node: AttributeNode) {
        node._tapHandler = gesture
    }
}

extension DragGestureModifier: _FocusGraphModifier {
    func stampHandler(on node: AttributeNode) {
        node._dragHandler = gesture
    }
}

extension OnPasteModifier: _FocusGraphModifier {
    func stampHandler(on node: AttributeNode) {
        node._pasteHandler = handler
    }
}

extension OnHoverModifier: _FocusGraphModifier {
    func stampHandler(on node: AttributeNode) {
        node._hoverHandler = handler
        #if DEBUG
        // Surface a stable-coded framework warning for the only
        // suspicious policy + .onHover pairing. .clickToLock /
        // .clickOnly compose orthogonally; .disabled IS the intended
        // pairing. .hoverFollows duplicates the framework's built-in
        // focus motion — almost always a sign the user wanted .disabled.
        if let env = GraphContext.currentEnvironment,
           env.mouseFocusPolicy == .hoverFollows
        {
            DebugStream.shared.emitWarning(
                .onHoverWithHoverFollows,
                message: """
                .onHover registered under .mouseFocusPolicy(.hoverFollows). \
                The framework will move keyboard focus on hover AND fire \
                this callback. If you want full control, use \
                .mouseFocusPolicy(.disabled). To intentionally keep both \
                behaviours, suppress with \
                DebugStream.shared.suppressWarning(.onHoverWithHoverFollows).
                """,
                nodeID: node.id.path.map { "\($0)" }.joined(separator: ".")
            )
        }
        #endif
    }
}

/// Protocol for modifiers that fire lifecycle events at appearance/update.
/// Called from `fireLifecycleIfNeeded` on every construct + update pass —
/// the modifier itself decides whether the event should fire (e.g. once-only
/// for onAppear, only-on-change for onChange).
protocol _LifecycleModifier {
    func onConstructOrUpdate(node: AttributeNode)
}

extension OnAppearModifier: _LifecycleModifier {
    func onConstructOrUpdate(node: AttributeNode) {
        if !node.didAppear {
            node.didAppear = true
            action()
        }
    }
}

extension OnChangeModifier: _LifecycleModifier {
    /// Compares the current `value` against the value previously stored on
    /// the node. Keeping the observation on the persistent node makes initial
    /// delivery happen once per appearance, even as view values are rebuilt.
    func onConstructOrUpdate(node: AttributeNode) {
        node.lastObservedValue = compareAndFire(previous: node.lastObservedValue)
    }
}

extension OnDisappearModifier: _LifecycleModifier {
    /// onDisappear captures its closure on the node during construct/update.
    /// The graph invokes the captured closure when the node is detached
    /// from the tree (see `AttributeGraph.fireDisappear(_:)`).
    func onConstructOrUpdate(node: AttributeNode) {
        node.onDisappearAction = action
    }
}

extension TaskModifier: _LifecycleModifier {
    /// Runs on construct *and* every update, which is what `.task(id:)` needs:
    /// the identity is compared on each pass and a changed one restarts the
    /// work. Cancellation is the graph's job — see `AttributeGraph.fireDisappear`.
    func onConstructOrUpdate(node: AttributeNode) {
        startIfNeeded(on: node)
    }
}

/// Called by the graph during node construction/update for modifier nodes.
/// Checks if the modifier needs focus or lifecycle integration and wires it up.
enum FocusGraphIntegration {

    /// After constructing or updating a modifier node, register any focus-related
    /// behavior with the FocusEngine.
    ///
    /// The handler is stamped whether or not the view is enabled, and put
    /// in the engine's tables only while it is.
    static func registerIfNeeded(modifier: any ViewModifier, node: AttributeNode) {
        guard let focusModifier = modifier as? any _FocusGraphModifier else { return }
        focusModifier.stampHandler(on: node)
        if GraphContext.currentEnvironment?.isEnabled ?? true {
            GraphContext.currentFocusEngine?.registerHandlers(of: node)
        }
    }

    /// Fire lifecycle events for newly constructed modifier nodes.
    static func fireLifecycleIfNeeded(modifier: any ViewModifier, node: AttributeNode) {
        if let lifecycle = modifier as? any _LifecycleModifier {
            lifecycle.onConstructOrUpdate(node: node)
        }
    }
}
