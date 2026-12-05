/// A two-dimensional shape that is also a view — SwiftUI's `Shape`.
///
/// A shape describes its outline for the rectangle it is given, in cells,
/// and is drawn through a ``Canvas``: it fills what its container offers, as
/// a canvas does, and a shape on its own is filled with the foreground.
/// ``fill(_:style:)`` and ``stroke(_:)`` choose the colour and the way it is
/// drawn.
///
/// ```swift
/// struct Wedge: Shape {
///     func path(in rect: CanvasRect) -> Path {
///         Path { path in
///             let right = rect.x + rect.width, bottom = rect.y + rect.height
///             path.addLines([CanvasPoint(x: rect.x, y: rect.y),
///                            CanvasPoint(x: right, y: bottom),
///                            CanvasPoint(x: rect.x, y: bottom)])
///             path.closeSubpath()
///         }
///     }
/// }
///
/// Wedge().fill(theme.accent).frame(width: 12, height: 4)
/// ```
///
/// A shape with no colour of its own takes the foreground: the colour a
/// `.foreground(_:)` around it states, else the theme's
/// ``Theme/foreground``. Where that is ``Color/default`` — the terminal's
/// own text colour, which no program can paint as a background — a fill
/// draws it as block glyphs, `█`, `▀` and `▄`, in that colour.
public protocol Shape: TerminalView {
    /// The shape's outline when it is drawn in `rect`, in cells.
    ///
    /// A fill takes each half cell whose centre is inside the path. A
    /// stroke is drawn inside the shape's frame: `rect` is inset by half a
    /// dot on every side, so an outline along its edges stays in the frame.
    func path(in rect: CanvasRect) -> Path
}

extension Shape {
    /// A shape on its own is filled with the foreground.
    @_documentation(visibility: internal)
    public var body: ShapeView<Self> { fill() }

    /// The shape filled with `color`, or with the foreground when it is nil:
    /// half cells, two to a cell, each taken when its centre is inside the
    /// path as `style` decides it.
    ///
    /// ```swift
    /// Circle().fill(theme.accent).frame(width: 10, height: 5)
    /// ```
    public func fill(_ color: Color? = nil, style: FillStyle = FillStyle()) -> ShapeView<Self> {
        ShapeView(shape: self, paint: .fill(color, style))
    }

    /// The shape's outline in `color`, or in the foreground when it is nil,
    /// drawn inside its frame.
    ///
    /// A ``Rectangle`` and a ``RoundedRectangle``, whose edges lie on cell
    /// boundaries, are outlined in box-drawing glyphs, one cell thick:
    /// `┌─┐` and `╭─╮`. Any other shape is stroked in braille dots, or at
    /// the resolution a ``TerminalView/canvasResolution(_:)`` around it
    /// sets.
    ///
    /// ```swift
    /// Ellipse().stroke(theme.border).frame(width: 16, height: 4)
    /// ```
    public func stroke(_ color: Color? = nil) -> ShapeView<Self> {
        if let aligned = self as? any CellAlignedShape {
            return ShapeView(shape: self, paint: .outline(color, aligned.outlineGlyphs))
        }
        return ShapeView(shape: self, paint: .stroke(color))
    }
}

/// A shape filled or stroked in a colour: what ``Shape/fill(_:style:)`` and
/// ``Shape/stroke(_:)`` return, and a shape's own body.
///
/// It is drawn through a ``Canvas``, so it fills what its container offers
/// and is transparent wherever the shape does not reach.
public struct ShapeView<Content: Shape>: TerminalView {
    let shape: Content
    let paint: ShapePaint

    @_documentation(visibility: internal)
    public var body: Canvas {
        let shape = shape, paint = paint
        return Canvas { context, size in
            paint.draw(shape, in: context, size: size)
        }
    }
}

/// How a ``ShapeView`` draws its shape. A nil colour is the foreground.
enum ShapePaint: Sendable {
    /// The inside of the path, on half cells.
    case fill(Color?, FillStyle)
    /// The path's outline, at the context's stroke resolution.
    case stroke(Color?)
    /// The frame's edge cells, in box-drawing glyphs.
    case outline(Color?, BoxGlyphs)

    func draw(_ shape: some Shape, in context: GraphicsContext, size: CanvasSize) {
        switch self {
        case .fill(let color, let style):
            context.fill(shape.path(in: CanvasRect(x: 0, y: 0, width: size.width, height: size.height)),
                         with: Self.shading(color), style: style)
        case .stroke(let color):
            // Half a sample in from each edge: a sample is taken by the
            // corner it lies past, so an outline on the far edges would
            // fall just outside the frame.
            let insetX = 0.5 / Double(context.resolution.columnsPerCell)
            let insetY = 0.5 / Double(context.resolution.rowsPerCell)
            let inside = CanvasRect(x: insetX, y: insetY,
                                    width: max(0, size.width - 2 * insetX),
                                    height: max(0, size.height - 2 * insetY))
            context.stroke(shape.path(in: inside), with: Self.shading(color))
        case .outline(let color, let glyphs):
            let ink = context.colour(of: Self.shading(color))
            let columns = Int(size.width), rows = Int(size.height)
            context.drawCells(columns: columns, rows: rows) { column, row in
                glyphs.glyph(column: column, row: row, columns: columns, rows: rows)
                    .map { CanvasCell($0, foreground: ink) }
            }
        }
    }

    private static func shading(_ color: Color?) -> GraphicsContext.Shading {
        color.map(GraphicsContext.Shading.color) ?? .foreground
    }
}

/// A shape whose edges lie on cell boundaries, so its outline is drawn in
/// box-drawing glyphs rather than dots.
protocol CellAlignedShape {
    /// The glyphs its outline is drawn in.
    var outlineGlyphs: BoxGlyphs { get }
}

/// The eight glyphs of a box's outline, one cell thick.
struct BoxGlyphs: Equatable, Sendable {
    var topLeading: Character
    var topTrailing: Character
    var bottomLeading: Character
    var bottomTrailing: Character
    var top: Character
    var bottom: Character
    var leading: Character
    var trailing: Character

    /// Light lines meeting square (U+250C, U+2510, U+2514, U+2518), which
    /// no ``BorderStyle`` draws: its `.plain` is ASCII.
    static let square = BoxGlyphs(topLeading: "┌", topTrailing: "┐", bottomLeading: "└", bottomTrailing: "┘",
                                  top: "─", bottom: "─", leading: "│", trailing: "│")

    init(topLeading: Character, topTrailing: Character, bottomLeading: Character, bottomTrailing: Character,
         top: Character, bottom: Character, leading: Character, trailing: Character) {
        self.topLeading = topLeading
        self.topTrailing = topTrailing
        self.bottomLeading = bottomLeading
        self.bottomTrailing = bottomTrailing
        self.top = top
        self.bottom = bottom
        self.leading = leading
        self.trailing = trailing
    }

    /// The glyphs `.border(style)` frames a view in.
    init(_ style: BorderStyle) {
        self.init(topLeading: style.topLeft, topTrailing: style.topRight,
                  bottomLeading: style.bottomLeft, bottomTrailing: style.bottomRight,
                  top: style.top, bottom: style.bottom, leading: style.leading, trailing: style.trailing)
    }

    /// The glyph of cell (`column`, `row`) of a box `columns` × `rows`, or
    /// nil inside it. A box one row tall is a line across, and one column
    /// wide a line down.
    func glyph(column: Int, row: Int, columns: Int, rows: Int) -> Character? {
        if rows == 1 { return top }
        if columns == 1 { return leading }
        let isTop = row == 0, isBottom = row == rows - 1
        let isLeading = column == 0, isTrailing = column == columns - 1
        switch (isTop, isBottom, isLeading, isTrailing) {
        case (true, _, true, _): return topLeading
        case (true, _, _, true): return topTrailing
        case (_, true, true, _): return bottomLeading
        case (_, true, _, true): return bottomTrailing
        case (true, _, _, _): return top
        case (_, true, _, _): return bottom
        case (_, _, true, _): return leading
        case (_, _, _, true): return trailing
        default: return nil
        }
    }
}
