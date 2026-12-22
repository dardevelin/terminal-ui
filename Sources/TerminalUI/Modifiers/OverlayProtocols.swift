/// A modifier with content of its own beside the view it modifies: the
/// graph keeps it as the modifier node's second child.
protocol _ExtraContentModifier {
    associatedtype Extra: TerminalView
    var extraContent: Extra { get }
    /// Whether the content is there now; a modal's is while it is presented.
    var hasExtraContent: Bool { get }
}

extension _ExtraContentModifier {
    var hasExtraContent: Bool { true }
}

protocol _OverlayModifierProtocol: _ExtraContentModifier {
    var overlayAlignment: Alignment { get }
}

protocol _BackgroundViewModifierProtocol: _ExtraContentModifier {
    var backgroundAlignment: Alignment { get }
}

protocol _ModalModifierProtocol: _ExtraContentModifier {
    var modalIsPresented: Bool { get }
    var modalPlacement: PresentationPlacement { get }
    var modalDismissal: (() -> Void)? { get }
}

// MARK: - Conformances

extension OverlayModifier: _OverlayModifierProtocol {
    var overlayAlignment: Alignment { alignment }
    var extraContent: Overlay { overlay }
}

extension BackgroundViewModifier: _BackgroundViewModifierProtocol {
    var backgroundAlignment: Alignment { alignment }
    var extraContent: Background { background }
}

extension ModalModifier: _ModalModifierProtocol {
    var modalIsPresented: Bool { isPresented }
    var modalPlacement: PresentationPlacement { placement }
    var modalDismissal: (() -> Void)? { dismissal }
    var extraContent: ModalContent { content }
    var hasExtraContent: Bool { isPresented }
}
