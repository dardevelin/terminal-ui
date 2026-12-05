/// The proportions of a terminal cell, which round shapes are drawn to.
enum CellProportion {
    /// Columns that span the height of one row: a cell is about twice as
    /// tall as it is wide in the monospaced fonts terminals use (JetBrains
    /// Mono's advance is 600 of 1000 units against a line of 1.2 em), so a
    /// shape that looks round is twice as many columns across as rows down.
    static let columnsPerRow = 2.0
}

/// A rectangle that fills its frame — SwiftUI's `Rectangle`.
///
/// Filled, it paints every cell of its frame. Stroked, its edges lie on cell
/// boundaries, so its outline is drawn in box-drawing glyphs inside the
/// frame, `┌─┐`, or in a ``BorderStyle`` with ``stroke(_:style:)``.
///
/// ```swift
/// Rectangle().fill(theme.accentSubtle).frame(height: 3)
/// Rectangle().stroke(theme.border).frame(width: 20, height: 5)
/// ```
public struct Rectangle: Shape, CellAlignedShape {
    /// A rectangle that fills its frame.
    public init() {}

    /// The whole of `rect`.
    public func path(in rect: CanvasRect) -> Path {
        Path(rect)
    }

    var outlineGlyphs: BoxGlyphs { .square }

    /// The rectangle's outline in `color`, or in the foreground when it is
    /// nil, drawn in `style`'s glyphs inside its frame — the frame
    /// `.border(style)` draws around a view, as a view of its own.
    ///
    /// ```swift
    /// Rectangle().stroke(theme.accent, style: .heavy).frame(width: 12, height: 4)
    /// ```
    public func stroke(_ color: Color? = nil, style: BorderStyle) -> ShapeView<Rectangle> {
        ShapeView(shape: self, paint: .outline(color, BoxGlyphs(style)))
    }
}

/// A rectangle with rounded corners — SwiftUI's `RoundedRectangle`.
///
/// `cornerRadius` is in rows. A cell is about twice as tall as it is wide,
/// so a corner that looks round is twice as many columns across, and a fill
/// rounds its corners on half cells. Stroked, its outline is drawn in the
/// rounded box-drawing glyphs, `╭─╮`, whatever the radius above zero: a
/// cell's glyph has one curve.
///
/// ```swift
/// RoundedRectangle(cornerRadius: 1).fill(theme.backgroundRaised).frame(width: 16, height: 4)
/// RoundedRectangle(cornerRadius: 1).stroke(theme.accent).frame(width: 16, height: 4)
/// ```
public struct RoundedRectangle: Shape, CellAlignedShape {
    /// How far each corner's curve reaches, in rows; across, twice as many
    /// columns. No more than half the frame is rounded.
    public var cornerRadius: Double

    /// A rectangle whose corners curve over `cornerRadius` rows. A radius of
    /// zero is a ``Rectangle``.
    public init(cornerRadius: Double) {
        self.cornerRadius = cornerRadius
    }

    /// `rect`, its corners quarter ellipses `cornerRadius` rows down and
    /// twice as many columns across.
    public func path(in rect: CanvasRect) -> Path {
        Path(roundedRect: rect, cornerSize: CanvasSize(width: cornerRadius * CellProportion.columnsPerRow,
                                                       height: cornerRadius))
    }

    var outlineGlyphs: BoxGlyphs { cornerRadius > 0 ? BoxGlyphs(.rounded) : .square }
}

/// A circle centred in its frame — SwiftUI's `Circle`.
///
/// It is as wide as its frame allows and looks as tall as it is wide: twice
/// as many columns across as rows down, since a cell is about twice as
/// tall as it is wide. A fill is drawn on half cells; a stroke in braille
/// dots.
///
/// ```swift
/// Circle().fill(theme.success).frame(width: 10, height: 5)
/// ```
public struct Circle: Shape {
    /// A circle centred in its frame.
    public init() {}

    /// The largest circle centred in `rect`.
    public func path(in rect: CanvasRect) -> Path {
        let diameter = min(rect.width, rect.height * CellProportion.columnsPerRow)
        let rows = diameter / CellProportion.columnsPerRow
        return Path(ellipseIn: CanvasRect(x: rect.x + (rect.width - diameter) / 2,
                                          y: rect.y + (rect.height - rows) / 2,
                                          width: diameter, height: rows))
    }
}

/// An ellipse that fills its frame — SwiftUI's `Ellipse`.
///
/// ```swift
/// Ellipse().stroke(theme.accent).frame(width: 24, height: 6)
/// ```
public struct Ellipse: Shape {
    /// An ellipse inscribed in its frame.
    public init() {}

    /// The ellipse inscribed in `rect`.
    public func path(in rect: CanvasRect) -> Path {
        Path(ellipseIn: rect)
    }
}

/// A rectangle whose shorter ends are rounded into half circles — SwiftUI's
/// `Capsule`, the shape of a pill or a badge.
///
/// ```swift
/// Capsule().fill(theme.accent).frame(width: 12, height: 2)
/// ```
public struct Capsule: Shape {
    /// A capsule that fills its frame.
    public init() {}

    /// `rect`, its shorter sides rounded into half circles.
    public func path(in rect: CanvasRect) -> Path {
        let shorterInColumns = min(rect.width, rect.height * CellProportion.columnsPerRow)
        return Path(roundedRect: rect, cornerSize: CanvasSize(
            width: shorterInColumns / 2,
            height: shorterInColumns / 2 / CellProportion.columnsPerRow))
    }
}

/// A colour is a view that fills the space it is offered, as SwiftUI's
/// `Color` is — greedy on both axes, like a ``Canvas``.
///
/// ```swift
/// VStack {
///     Text("Header")
///     theme.backgroundRaised       // takes every row the stack leaves
/// }
/// ```
///
/// `.background(_:)`, `.foreground(_:)` and `.border(_:color:edges:)` take a
/// colour as before.
extension Color: TerminalView {
    @_documentation(visibility: internal)
    public var body: ShapeView<Rectangle> {
        Rectangle().fill(self)
    }
}
