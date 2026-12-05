/// Payload of `.fixedSize(horizontal:vertical:)` — the axes on which the
/// view takes its ideal size whatever it is offered.
public struct FixedSizeModifier: ViewModifier {
    @_documentation(visibility: internal)
    public typealias ModifierType = (Bool, Bool)
    /// Whether the view takes its ideal width.
    public let horizontal: Bool
    /// Whether the view takes its ideal height.
    public let vertical: Bool
}

extension TerminalView {
    /// Give this view its ideal size on both axes, whatever its container
    /// offers, as SwiftUI's `fixedSize()` does.
    ///
    /// The same as `fixedSize(horizontal: true, vertical: true)`.
    public func fixedSize() -> ModifiedView<Self, FixedSizeModifier> {
        fixedSize(horizontal: true, vertical: true)
    }

    /// Give this view its ideal size on the axes asked for, whatever its
    /// container offers, as SwiftUI's `fixedSize(horizontal:vertical:)`
    /// does.
    ///
    /// The ideal width is the one the view measures to with nothing in
    /// its way: a `Text`'s longest line, unwrapped. So a `Text` fixed
    /// across in a slot too narrow for it stays on its lines and runs past
    /// the slot's trailing edge, instead of wrapping. The ideal height is
    /// every row the view takes at its width, so fixed down it runs past
    /// the foot of a slot too short for it, instead of being cut. Either
    /// way it starts at the slot's top-leading corner, and what runs past
    /// is drawn, not clipped — over whatever lies there, under whatever is
    /// drawn after it. Its container makes room for the size it measures
    /// to, as far as it has room to make.
    ///
    /// A view that would take all the space it is offered — a `Spacer`, a
    /// `.frame(maxWidth: .infinity)` — takes its ideal size instead on a
    /// fixed axis, and still fills one left free.
    public func fixedSize(horizontal: Bool, vertical: Bool) -> ModifiedView<Self, FixedSizeModifier> {
        ModifiedView(content: self, modifier: FixedSizeModifier(horizontal: horizontal, vertical: vertical))
    }
}
