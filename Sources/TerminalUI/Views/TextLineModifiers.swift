// SwiftUI's three knobs on how `Text` lays its rows out: `lineLimit`,
// `truncationMode` and `multilineTextAlignment`. Each is an environment
// value, so a modifier on a stack reaches every `Text` beneath it and the
// innermost setting wins.
//
// They sit on top of `TextWrapMode`, which says how one logical line becomes
// rows: `.wrap` breaks it at words, `.none` and `.truncate` keep it to one
// row. A line limit then caps the rows the whole text takes, whichever way
// they were made, and marks the cut with an ellipsis where `truncationMode`
// says. `TextRows` is the one implementation both the measurer and the
// renderer go through.

/// How the rows of wrapped text line up with one another.
///
/// Rows are aligned to the text's widest row, as in SwiftUI: a single row
/// stays where it is, and where the block sits is up to its stack's
/// alignment. A paragraph that wraps to fill its width has a widest row
/// close to that width, so its rows centre in it.
public enum TextAlignment: Sendable, Hashable, CaseIterable {
    /// Each row starts at the leading edge. The default.
    case leading
    /// Each row is centred; a cell left over goes after it.
    case center
    /// Each row ends at the trailing edge.
    case trailing

    /// The cells to leave before a row `rowWidth` cells wide in a block
    /// whose widest row is `blockWidth`.
    func indent(ofRowWidth rowWidth: Int, in blockWidth: Int) -> Int {
        let slack = max(0, blockWidth - rowWidth)
        switch self {
        case .leading: return 0
        case .center: return slack / 2
        case .trailing: return slack
        }
    }
}

/// The rows a `Text` may take: at least ``reserved``, at most ``maximum``.
///
/// Set with `lineLimit(_:)` and its range and `reservesSpace` forms;
/// ``EnvironmentValues/lineLimit`` reads and writes the maximum alone.
struct TextLineLimits: Sendable, Hashable {
    /// Rows the text takes even when it needs fewer, left blank below it.
    let reserved: Int
    /// Rows past which the text is cut, or nil for as many as it needs.
    /// Never less than one: a cut leaves a row to show the ellipsis on.
    let maximum: Int?

    init(reserved: Int = 0, maximum: Int? = nil) {
        self.reserved = max(0, reserved)
        self.maximum = maximum.map { max(1, $0) }
    }

    /// Rows the text takes when it would draw `rowCount`.
    func height(forRowCount rowCount: Int) -> Int {
        max(reserved, maximum.map { min(rowCount, $0) } ?? rowCount)
    }
}

extension Text {
    /// Where an ellipsis goes when text is cut — SwiftUI's
    /// `Text.TruncationMode`, the same type as ``TextTruncationEdge``.
    public typealias TruncationMode = TextTruncationEdge
}

extension EnvironmentValues {
    /// The most rows a `Text` here takes, or nil for as many as it needs —
    /// SwiftUI's `lineLimit`. Text cut short ends its last row with an
    /// ellipsis, placed by ``truncationMode``. Set with `lineLimit(_:)`;
    /// writing it here clears any rows a `reservesSpace` or range form
    /// reserved.
    public var lineLimit: Int? {
        get { textLineLimits.maximum }
        set { textLineLimits = TextLineLimits(maximum: newValue) }
    }
}

extension TerminalView {
    /// Cap the rows every `Text` in this view takes, as SwiftUI's
    /// `lineLimit(_:)`. Text that needs more is cut, and its last row shown
    /// ends with an ellipsis — or, under ``truncationMode(_:)``, the
    /// ellipsis goes where that says. `nil` lifts an enclosing limit.
    ///
    /// ```swift
    /// Text(message.body).lineLimit(2)   // two rows, the second ending in …
    /// ```
    ///
    /// The limit counts rows, however they were made: wrapped rows under
    /// the default ``TextWrapMode/wrap``, or one per line under
    /// `.wrap(.none)` and `.wrap(.truncate(_:))`. Editors — `TextInput`,
    /// `TextArea`, `PromptInput` — lay out their own rows and ignore it,
    /// as a caret must always have a row to stand on.
    public func lineLimit(_ limit: Int?) -> some TerminalView {
        environment(\.lineLimit, limit)
    }

    /// Cap the rows every `Text` in this view takes at `limit`, and with
    /// `reservesSpace` take that many even when the text needs fewer — so
    /// a card's summary keeps its height whether it runs to one row or
    /// three. As SwiftUI's `lineLimit(_:reservesSpace:)`.
    public func lineLimit(_ limit: Int, reservesSpace: Bool) -> some TerminalView {
        environment(\.textLineLimits,
                    TextLineLimits(reserved: reservesSpace ? limit : 0, maximum: limit))
    }

    /// Have every `Text` in this view take between `limits.lowerBound` and
    /// `limits.upperBound` rows: rows below the lower bound are left blank,
    /// and text past the upper bound is cut with an ellipsis.
    public func lineLimit(_ limits: ClosedRange<Int>) -> some TerminalView {
        environment(\.textLineLimits,
                    TextLineLimits(reserved: limits.lowerBound, maximum: limits.upperBound))
    }

    /// Have every `Text` in this view take at least `limits.lowerBound`
    /// rows, and as many more as it needs.
    public func lineLimit(_ limits: PartialRangeFrom<Int>) -> some TerminalView {
        environment(\.textLineLimits, TextLineLimits(reserved: limits.lowerBound))
    }

    /// Have every `Text` in this view take at most `limits.upperBound` rows,
    /// as ``lineLimit(_:)-(Int?)`` does.
    public func lineLimit(_ limits: PartialRangeThrough<Int>) -> some TerminalView {
        lineLimit(limits.upperBound)
    }

    /// Where every `Text` in this view puts the ellipsis when a line limit
    /// cuts it, as SwiftUI's `truncationMode(_:)`: `.tail` (the default)
    /// keeps the start and ends the last row shown with it, `.head` keeps
    /// the end and opens the first row shown with it, `.middle` keeps both
    /// ends with the ellipsis between.
    ///
    /// ```swift
    /// Text(path).lineLimit(1).truncationMode(.head)   // …/Rendering/Compositor.swift
    /// ```
    ///
    /// `.wrap(.truncate(_:))` names its own edge for each line it shortens;
    /// this places the cut a line limit makes.
    public func truncationMode(_ mode: Text.TruncationMode) -> some TerminalView {
        environment(\.truncationMode, mode)
    }

    /// How every `Text` in this view lines its rows up, as SwiftUI's
    /// `multilineTextAlignment(_:)`. Rows are aligned to the text's widest
    /// row, so a single-row label stays where its stack puts it, and a
    /// paragraph's rows line up among themselves.
    ///
    /// ```swift
    /// Text("Nothing here yet.\nPress n to add a task.")
    ///     .multilineTextAlignment(.center)
    /// ```
    ///
    /// Editors keep their rows at the leading edge.
    public func multilineTextAlignment(_ alignment: TextAlignment) -> some TerminalView {
        environment(\.multilineTextAlignment, alignment)
    }
}
