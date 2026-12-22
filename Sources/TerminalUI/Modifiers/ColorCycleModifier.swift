import Foundation

/// Payload of `.colorCycle(…)`: which cells take the moving colours, and how
/// those lie and move.
public struct ColorCycleModifier: ViewModifier {
    @_documentation(visibility: internal)
    public typealias ModifierType = ColorCycle
    let cycle: ColorCycle
}

/// Colours in a ring, lying along a view and moving through it.
@_documentation(visibility: internal)
public struct ColorCycle: Sendable, Equatable {
    /// The one colour replaced, or nil for every character's.
    let replaced: Color?
    /// The ring in steps too small to see apart: the colours given, the last
    /// blending back into the first.
    let ring: [Color]
    /// The cells one turn of the ring lies over.
    let wavelength: Int
    /// The seconds one turn takes to pass a cell; negative moves it back.
    let period: Double
    let axis: Axis
    let isPaused: Bool

    /// Steps to a ring. More would cost frames no eye tells apart.
    static let steps = 64
    /// The least time between two of its frames, twenty a second: each frame
    /// sends the colour of every cell it moves through.
    static let leastInterval = 1.0 / 20.0

    init(replaced: Color?, colors: [Color], wavelength: Int, period: Double, axis: Axis, isPaused: Bool) {
        self.replaced = replaced
        ring = colors.count < 2 ? colors
            : Array(Color.ramp(through: colors + [colors[0]], count: Self.steps + 1).dropLast())
        self.wavelength = max(1, wavelength)
        self.period = period
        self.axis = axis
        self.isPaused = isPaused
    }

    /// Whether the colours are moving, and so want frames.
    var moves: Bool { !isPaused && ring.count > 1 && period.isFinite && period != 0 }

    /// How long a frame of it holds: until the ring has moved a step.
    var interval: Double { max(Self.leastInterval, abs(period) / Double(Self.steps)) }

    /// Where the ring is, in turns from 0 up to 1, `seconds` after `phase`.
    func phase(after seconds: Double, from phase: Double) -> Double {
        let turns = phase + seconds / period
        return turns - turns.rounded(.down)
    }

    /// The colour `distance` cells along the view with the ring at `phase`.
    func color(at distance: Int, phase: Double) -> Color {
        let turns = Double(distance) / Double(wavelength) - phase
        let step = Int(((turns - turns.rounded(.down)) * Double(ring.count)).rounded(.down))
        return ring[min(step, ring.count - 1)]
    }

    /// Recolour what a view drew in `rect`: the cells that are not as they
    /// were in `before`, that rect's cells row by row.
    func recolor(_ buffer: inout CellBuffer, in rect: Rect, since before: [Cell], phase: Double) {
        guard !ring.isEmpty else { return }
        for row in 0..<rect.height {
            for column in 0..<rect.width {
                let x = rect.x + column, y = rect.y + row
                let cell = buffer[x, y]
                // A wide glyph's right half goes with its left.
                guard !cell.isContinuation, cell != before[row * rect.width + column] else { continue }
                let color = color(at: axis == .horizontal ? column : row, phase: phase)
                var style = cell.style
                if let replaced {
                    if style.foreground == replaced { style.foreground = color }
                    if style.background == replaced { style.background = color }
                } else if cell.character != " " {
                    style.foreground = color
                }
                buffer.restyle(style, x: x, y: y)
            }
        }
    }
}

extension TerminalView {
    /// Move `colors` through this view: what it draws stays where it is, and
    /// its colours travel along it, one blending into the next and the last
    /// into the first.
    ///
    /// This is the colour cycling of indexed-colour art: motion for the
    /// price of colour alone. A label can shimmer while work goes on, or one
    /// part of a row glow:
    ///
    /// ```swift
    /// Text("Thinking…")
    ///     .colorCycle(through: [theme.foregroundMuted, theme.foregroundMuted, theme.accent])
    ///
    /// HStack {
    ///     Text("●").foreground(theme.success)
    ///     Text("live")
    /// }
    /// .colorCycle(theme.success, through: [theme.success, theme.successSubtle], paused: !isLive)
    /// ```
    ///
    /// Given a `color`, only what is drawn in exactly that colour changes,
    /// text and background alike, and the rest of the view keeps its own.
    /// With none, every character does, over the background it has.
    ///
    /// Colours blend in Oklab, as ``Color/ramp(through:count:)`` blends them.
    /// Only the drawing runs again as they move: no body does. The view asks
    /// for at most twenty frames a second, and for none while it is paused,
    /// is not drawn, or has fewer than two colours, so an app then stays
    /// idle. Pause it for people who ask for less motion, and never let the
    /// movement alone say something.
    ///
    /// - Parameters:
    ///   - color: The colour to replace, or nil for every character's.
    ///   - colors: The colours, in the order they lie along the view.
    ///   - wavelength: How many cells all of them lie over.
    ///   - period: How many seconds they take to pass a cell. They move
    ///     toward the trailing or the bottom edge; a negative period moves
    ///     them the other way, and zero not at all.
    ///   - axis: Whether they lie along the view's columns or its rows.
    ///   - paused: Whether they are held where they are.
    public func colorCycle(_ color: Color? = nil, through colors: [Color], wavelength: Int = 24,
                           period: Double = 2, axis: Axis = .horizontal,
                           paused: Bool = false) -> ModifiedView<Self, ColorCycleModifier> {
        ModifiedView(content: self, modifier: ColorCycleModifier(
            cycle: ColorCycle(replaced: color, colors: colors, wavelength: wavelength, period: period,
                              axis: axis, isPaused: paused)))
    }
}
