/// Flexible empty space that fills the parent stack's free axis.
///
/// Inside an `HStack`, a `Spacer` consumes remaining horizontal space.
/// Inside a `VStack`, a `Spacer` consumes remaining vertical space.
/// Siblings split slack equally when multiple spacers are present.
///
/// A `Spacer` claims cells but paints nothing — whatever is beneath the
/// stack shows through. It is the elastic counterpart to the stacks'
/// `spacing:` parameter: `spacing` is a fixed gap between every pair of
/// children, a `Spacer` is a targeted push that absorbs however many
/// cells are left over. One `Spacer` right-aligns what follows it;
/// bracketing a child with two centers it; a trailing `Spacer` in a
/// ``VStack`` pins content to the top of a taller container.
///
/// ```swift
/// HStack {
///     Text("left")
///     Spacer()
///     Text("right")
/// }
/// ```
///
/// Give it a minimum, ``init(minLength:)``, to keep a gap however little
/// room the stack has.
public struct Spacer: TerminalView {
    /// The fewest cells the spacer takes along its stack's axis, or nil to
    /// let it shrink to nothing.
    public var minLength: Int?

    /// Creates a spacer; the axis it stretches on comes from the enclosing
    /// stack.
    public init() {
        minLength = nil
    }

    /// Creates a spacer that never shrinks below `minLength` cells along
    /// the axis of its enclosing stack: columns in an ``HStack``, rows in a
    /// ``VStack``.
    ///
    /// The stack counts the minimum in the size it measures, and when it is
    /// squeezed it keeps the gap and clips what comes after it instead. With
    /// room to spare the spacer grows as any other does: spacers in one
    /// stack share the room equally, except that none gets less than its
    /// minimum. `nil` behaves as ``init()``.
    ///
    /// SwiftUI's `minLength` is a `CGFloat` of points, and `nil` there means
    /// a system-chosen gap; here it is a count of cells, as `.frame` and
    /// `.padding` take, and `nil` means none.
    ///
    /// ```swift
    /// HStack {
    ///     Text(title)
    ///     Spacer(minLength: 2)
    ///     Text(shortcut)
    /// }
    /// ```
    public init(minLength: Int?) {
        self.minLength = minLength
    }

    @_documentation(visibility: internal)
    public var body: Never { fatalError() }
}
