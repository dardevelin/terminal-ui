/// Payload of `.hidden()`. Carries no data — presence is the whole signal.
public struct HiddenModifier: ViewModifier {
    @_documentation(visibility: internal)
    public typealias ModifierType = Bool
}

extension TerminalView {
    /// Keep this view's space and show nothing in it, as SwiftUI's
    /// `hidden()` does.
    ///
    /// The view is laid out as if it were shown, so its siblings sit where
    /// they would beside it, but none of it is drawn: what was drawn under
    /// it shows through. The pointer passes through it to what lies
    /// beneath, and nothing in it takes focus, by Tab, by a click or as
    /// the first focus of the screen.
    public func hidden() -> ModifiedView<Self, HiddenModifier> {
        ModifiedView(content: self, modifier: HiddenModifier())
    }
}
