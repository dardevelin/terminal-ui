/// The horizontal or the vertical dimension of a layout.
///
/// SwiftUI parity: `Axis`, with `Axis.Set` naming several at once —
/// `ScrollView([.horizontal, .vertical])`. The set is ``FrameAxes``, which
/// `.flexible(_:)` already took, so the two spellings are one type.
public enum Axis: Sendable, Hashable, CaseIterable {
    /// Across the screen: columns.
    case horizontal
    /// Down the screen: rows.
    case vertical

    /// A set of axes, such as the ones a scroll view scrolls along.
    public typealias Set = FrameAxes
}

extension FrameAxes {
    /// The set holding `axis` alone.
    public init(_ axis: Axis) {
        self = axis == .horizontal ? .horizontal : .vertical
    }
}
