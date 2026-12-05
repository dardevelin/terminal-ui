/// Payload of `.layoutPriority(_:)` — the order in which a stack too small
/// for its children serves them.
public struct LayoutPriorityModifier: ViewModifier {
    @_documentation(visibility: internal)
    public typealias ModifierType = Double
    /// The view's priority; a view that states none has 0.
    public let value: Double
}

extension TerminalView {
    /// Set the order in which the stack holding this view gives out its
    /// space, as SwiftUI's `layoutPriority(_:)` does. Higher is served
    /// first; a view that states none has priority 0.
    ///
    /// A `VStack` divides its height this way and an `HStack` its width,
    /// once the gaps between children are taken out. The children of the
    /// highest priority are served first, from what is left after keeping
    /// back what every lower-priority child must have: a size it states
    /// on that axis, with `.frame(width:)` or `.frame(height:)`, or the
    /// ideal size `.fixedSize()` fixes it at, and nothing for any other.
    /// Within one priority, the children that size themselves take what
    /// they measure in their order, as far as it reaches, and those that
    /// take what they are offered — a `Spacer`, a
    /// `.frame(maxWidth: .infinity)` — share what remains by their
    /// `flexible(_:grow:)` weights. Then the next priority down is served
    /// from what is left. So a label in a row too narrow for it wraps in
    /// what a higher-priority status beside it leaves, instead of pushing
    /// the status out of the row.
    ///
    /// While every child of a stack has the same priority, the stack
    /// divides its space as it would with none set. The priority is read
    /// through the modifiers around the view and from the body of a view
    /// that sets it on its content.
    public func layoutPriority(_ value: Double) -> ModifiedView<Self, LayoutPriorityModifier> {
        ModifiedView(content: self, modifier: LayoutPriorityModifier(value: value))
    }
}
