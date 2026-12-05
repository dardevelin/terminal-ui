/// Payload of `.offset(x:y:)` — how far the view is drawn from where its
/// container placed it, in whole cells.
public struct OffsetModifier: ViewModifier {
    @_documentation(visibility: internal)
    public typealias ModifierType = (Int, Int)
    /// Columns the view moves right; a negative count moves it left.
    public let x: Int
    /// Rows the view moves down; a negative count moves it up.
    public let y: Int
}

extension TerminalView {
    /// Draw this view moved by `x` columns and `y` rows, as SwiftUI's
    /// `offset(x:y:)` does.
    ///
    /// The view keeps its slot: its container lays it out, and its
    /// siblings, exactly as without the offset, and only the drawing moves.
    /// What the view draws is not clipped to the slot or to the views
    /// around it — reaching outside is the point — so it lands over
    /// whatever was drawn there before it, and anything drawn after it
    /// lands over it. A terminal cell holds one character, so a later
    /// sibling's blank cells cover it too. A scroll view still shows it
    /// only through its viewport.
    ///
    /// The pointer and the focus ring find the view where it is drawn,
    /// and so do the handlers of the modifiers around it that draw nothing
    /// of their own: `.offset(x: 4).onTapGesture { … }` is tapped where the
    /// view is.
    public func offset(x: Int = 0, y: Int = 0) -> ModifiedView<Self, OffsetModifier> {
        ModifiedView(content: self, modifier: OffsetModifier(x: x, y: y))
    }
}
