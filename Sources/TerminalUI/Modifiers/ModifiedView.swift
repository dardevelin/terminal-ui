/// A view wrapped with a modifier — the value `.modifier(_:)` and every
/// chainable modifier method (`.padding()`, `.foreground(_:)`,
/// `.onKeyPress { }`) return, as SwiftUI's `ModifiedContent` is.
///
/// For the framework's own modifiers it is pure composition data: the graph
/// turns the pair into a modifier node above the content's nodes, and its
/// `body` is `Never`. For a modifier you write, its body is the modifier's
/// ``ViewModifier/body(content:)``, run as any view's body is.
public struct ModifiedView<Content: TerminalView, Modifier: ViewModifier>: TerminalView {
    /// The wrapped view.
    public let content: Content
    /// The modifier value applied to ``content``.
    public let modifier: Modifier

    @_documentation(visibility: internal)
    public var body: Modifier.Body {
        modifier.body(content: _ViewModifier_Content(content: content))
    }
}

/// A modifier you apply to a view to make a different version of it, as in
/// SwiftUI: write ``body(content:)``, place `content` in it wherever the
/// view the modifier is applied to belongs, and apply it with
/// ``TerminalView/modifier(_:)``.
///
/// ```swift
/// struct Card: ViewModifier {
///     func body(content: Content) -> some TerminalView {
///         content
///             .padding(.horizontal, 1)
///             .border(.rounded)
///     }
/// }
///
/// extension TerminalView {
///     func card() -> some TerminalView { modifier(Card()) }
/// }
/// ```
///
/// A modifier is a view's equal in the graph. It may hold `@TerminalState`,
/// kept for each place the modifier is applied and across frames, and read
/// `@TerminalEnvironment`, which it sees as it stands where it is applied —
/// a value set on the content reaches the content and not the modifier.
/// Its body runs again when its stored properties or the content change,
/// or what it read does, and not otherwise:
///
/// ```swift
/// struct Collapsible: ViewModifier {
///     let title: String
///     @TerminalState private var isOpen = true
///
///     func body(content: Content) -> some TerminalView {
///         VStack(alignment: .leading) {
///             Button((isOpen ? "▾ " : "▸ ") + title) { isOpen.toggle() }
///             if isOpen { content }
///         }
///     }
/// }
/// ```
///
/// The framework's own modifiers — `.padding()`, `.border(_:)` and the
/// rest — conform with no body: the graph draws each of them itself.
public protocol ViewModifier {
    /// The payload type one of the framework's modifiers configures —
    /// informational; the graph dispatches on the concrete modifier type,
    /// not on this. A modifier you write leaves it out.
    associatedtype ModifierType = Void

    /// The type of view ``body(content:)`` returns, inferred from it; `Never`
    /// for the framework's own modifiers, which the graph draws itself.
    associatedtype Body: TerminalView = Never

    /// The view the modifier is applied to, as ``body(content:)`` receives
    /// it: place it in the body wherever that view belongs.
    typealias Content = _ViewModifier_Content<Self>

    /// The view the modifier makes of `content`, the view it is applied to.
    @TerminalViewBuilder func body(content: Content) -> Body
}

extension ViewModifier where Body == Never {
    /// The framework's own modifiers have no body to run: the graph draws
    /// each of them itself, and never calls this.
    public func body(content: Content) -> Never {
        fatalError("\(Self.self) is drawn by the graph and has no body")
    }
}

/// The view a ``ViewModifier`` is applied to, as its
/// ``ViewModifier/body(content:)`` receives it. Name it as the modifier's
/// `Content`; it is placed like any view, and modified like one.
///
/// In the graph it is a one-view group, transparent to the stack it stands
/// in as a `@TerminalViewBuilder` group is: placed in an `HStack` beside
/// other views, the content's own layout — a flexible frame, a spacer — is
/// the stack's to distribute, as if written there.
public struct _ViewModifier_Content<Modifier: ViewModifier>: TerminalView {
    /// Erased: one modifier type is applied to views of every type, and
    /// `Content` is named by the modifier alone, as SwiftUI's is.
    let content: any TerminalView

    @_documentation(visibility: internal)
    public var body: Never { fatalError() }
}

extension TerminalView {
    /// Applies a modifier to the view, and returns the view it makes: the
    /// modifier's ``ViewModifier/body(content:)`` with this view as its
    /// content.
    ///
    /// ```swift
    /// Text("Saved").modifier(Card())
    /// ```
    ///
    /// Each place a modifier is applied keeps its own `@TerminalState`.
    /// Wrap the call in a method of your own on ``TerminalView`` to apply a
    /// modifier the way the framework's are, as `.card()`.
    public func modifier<Modifier: ViewModifier>(_ modifier: Modifier) -> ModifiedView<Self, Modifier> {
        ModifiedView(content: self, modifier: modifier)
    }
}

/// Payload of `.foreground(_:)` — text color for the subtree.
public struct ForegroundModifier: ViewModifier {
    @_documentation(visibility: internal)
    public typealias ModifierType = Color
    /// The foreground color applied; inner modifiers win over outer ones.
    public let color: Color
    /// Whether `color` gives way to one stated above: a control's own label
    /// colour, which `.foreground(_:)` on the control replaces, as SwiftUI's
    /// foreground style does.
    var yieldsToStated = false
}

/// Payload of `.background(_:)` — fill color behind the subtree's rect.
public struct BackgroundModifier: ViewModifier {
    @_documentation(visibility: internal)
    public typealias ModifierType = Color
    /// The fill, or `nil` for none: the cells keep the ground they sit on.
    /// Only the framework's own views ask for none.
    let fill: Color?
    /// The fill color painted across the view's laid-out rect; `.default`
    /// for a modifier that paints none.
    public var color: Color { fill ?? .default }
}

/// Payload of `.bold()`. Carries no data — presence is the whole signal.
public struct BoldModifier: ViewModifier {
    @_documentation(visibility: internal)
    public typealias ModifierType = Bool
}

/// Payload of `.italic()`. Carries no data — presence is the whole signal.
public struct ItalicModifier: ViewModifier {
    @_documentation(visibility: internal)
    public typealias ModifierType = Bool
}

/// Payload of `.underline()`. Carries no data — presence is the whole
/// signal.
public struct UnderlineModifier: ViewModifier {
    @_documentation(visibility: internal)
    public typealias ModifierType = Bool
}

/// Payload of `.padding(_:)` — blank space inside the view's rect, per
/// edge.
public struct PaddingModifier: ViewModifier {
    @_documentation(visibility: internal)
    public typealias ModifierType = EdgeInsets
    /// Blank cells added on each side.
    public let insets: EdgeInsets

    /// 1.0's padding, which was the same on every side. Padding may differ
    /// by edge now, so this is the widest side; ``insets`` has each.
    @available(*, deprecated, message: "Padding may differ by edge; read insets")
    public var amount: Int {
        max(insets.top, insets.leading, insets.bottom, insets.trailing)
    }
}

/// Payload of `.border(_:color:edges:)` — a one-cell box-drawing frame.
public struct BorderModifier: ViewModifier {
    @_documentation(visibility: internal)
    public typealias ModifierType = BorderStyle
    /// Which box-drawing glyph set the frame uses.
    public let style: BorderStyle
    /// Colour for the frame glyphs. `nil` inherits the surrounding
    /// foreground, which is the historical behaviour.
    public let color: Color?
    /// Which sides are drawn, and therefore which sides inset the content.
    public let edges: BorderEdges

    /// Creates the payload `.border(_:color:edges:)` stores. Defaults draw
    /// all four sides in the inherited foreground colour.
    public init(style: BorderStyle, color: Color? = nil, edges: BorderEdges = .all) {
        self.style = style
        self.color = color
        self.edges = edges
    }
}

/// Payload of `.frame(...)` — fixed or bounded dimensions for the view's
/// rect.
///
/// `width` / `height` are `Int?` since SwiftUI doesn't accept `.infinity`
/// in those slots either ("fixed size or no constraint"); the min/max
/// bounds are ``FrameDimension`` so `.frame(maxWidth: .infinity)` opts
/// into flex distribution, while integer literals keep
/// `.frame(maxWidth: 40)` call sites working unchanged.
public struct FrameModifier: ViewModifier {
    @_documentation(visibility: internal)
    public typealias ModifierType = (Int?, Int?)
    /// Fixed width in cells; `nil` leaves width unconstrained.
    public let width: Int?
    /// Fixed height in rows; `nil` leaves height unconstrained.
    public let height: Int?
    /// Width floor; `nil` for no minimum.
    public var minWidth: FrameDimension?
    /// Width ceiling; `.infinity` opts into flex distribution, `nil` for
    /// no maximum.
    public var maxWidth: FrameDimension?
    /// Height floor; `nil` for no minimum.
    public var minHeight: FrameDimension?
    /// Height ceiling; `.infinity` opts into flex distribution, `nil` for
    /// no maximum.
    public var maxHeight: FrameDimension?
    /// Where the content sits when the frame is bigger than it is. Without
    /// this a view smaller than its frame had no stated placement rule and
    /// simply drew from the top-left corner.
    public var alignment: Alignment = .topLeading
}

/// Payload of `.id(_:)` — explicit identity for the view it wraps.
///
/// The graph puts ``id`` in the wrapped view's node path, so a new value
/// names a new view, built fresh in place of the old one. The `.id` itself
/// keeps its place, which is where `.scrollPosition(id:)` finds it.
public struct IDModifier: ViewModifier {
    @_documentation(visibility: internal)
    public typealias ModifierType = AnyHashable
    /// The erased identity value; `.scrollPosition(id:)` matches against
    /// it.
    public let id: AnyHashable
}

// Chainable modifier methods on all TerminalViews
extension TerminalView {
    /// Set the text color for this view and its descendants. Inner
    /// `.foreground` calls win over outer ones, so a subtree can override
    /// its container's color.
    public func foreground(_ color: Color) -> ModifiedView<Self, ForegroundModifier> {
        ModifiedView(content: self, modifier: ForegroundModifier(color: color))
    }

    /// A control's label colour: `accent` when the control states one of
    /// its own — a validation colour, a dialog's destructive action —
    /// otherwise the theme's ``Theme/foreground``, unless a colour is stated
    /// above the control, which it takes instead; muted while the control
    /// cannot be used, whatever is stated.
    func labelForeground(enabled: Bool, theme: any Theme, accent: Color? = nil)
        -> ModifiedView<Self, ForegroundModifier> {
        let modifier = switch (enabled, accent) {
        case (false, _): ForegroundModifier(color: theme.foregroundMuted)
        case (true, let accent?): ForegroundModifier(color: accent)
        case (true, nil): ForegroundModifier(color: theme.foreground, yieldsToStated: true)
        }
        return ModifiedView(content: self, modifier: modifier)
    }

    /// Fill the view's cells with a background color. Covers the view's
    /// laid-out rect, including padding applied *inside* this modifier —
    /// order the chain as `.padding().background(...)` to color the padded
    /// area.
    public func background(_ color: Color) -> ModifiedView<Self, BackgroundModifier> {
        ModifiedView(content: self, modifier: BackgroundModifier(fill: color))
    }

    /// Fill with `color`, or with nothing when it is `nil`: the cells keep
    /// the ground they sit on. `Color.default` cannot say that — it paints
    /// the terminal's own ground over a themed panel. One modifier for
    /// both, so a view whose fill comes and goes, such as a row's selection,
    /// keeps its identity.
    func background(orInherit color: Color?) -> ModifiedView<Self, BackgroundModifier> {
        ModifiedView(content: self, modifier: BackgroundModifier(fill: color))
    }

    /// Render descendant text bold (SGR 1). Terminals map this to a heavier
    /// face, a brighter color, or both — the terminal's choice, not the
    /// framework's.
    public func bold() -> ModifiedView<Self, BoldModifier> {
        ModifiedView(content: self, modifier: BoldModifier())
    }

    /// Render descendant text italic (SGR 3). Some terminal/font pairs
    /// substitute reverse video or ignore it; use color or ``bold()`` when
    /// the distinction must survive everywhere.
    public func italic() -> ModifiedView<Self, ItalicModifier> {
        ModifiedView(content: self, modifier: ItalicModifier())
    }

    /// Underline descendant text (SGR 4). Reliable across terminals, which
    /// makes it the safest emphasis for links and active selections.
    public func underline() -> ModifiedView<Self, UnderlineModifier> {
        ModifiedView(content: self, modifier: UnderlineModifier())
    }

    /// Inset the view by `amount` cells on all four sides (default 1).
    /// Cells are ~twice as tall as wide, so equal insets look taller than
    /// they are wide — 1 is usually enough.
    public func padding(_ amount: Int = 1) -> ModifiedView<Self, PaddingModifier> {
        padding(EdgeInsets(.all, amount))
    }

    /// Inset the view by `length` cells on `edges` only (default 1) — a gap
    /// beside a rail, room on the sides of a chip without rows above and
    /// below it. SwiftUI parity: `padding(_:_:)`.
    ///
    /// ```swift
    /// Text(message)
    ///     .padding(.leading, 1)
    ///     .border(.heavy, color: accent, edges: .leading)
    /// ```
    public func padding(_ edges: Edge.Set, _ length: Int = 1) -> ModifiedView<Self, PaddingModifier> {
        padding(EdgeInsets(edges, length))
    }

    /// Inset the view by a different number of cells on each side.
    /// SwiftUI parity: `padding(_ insets: EdgeInsets)`.
    public func padding(_ insets: EdgeInsets) -> ModifiedView<Self, PaddingModifier> {
        ModifiedView(content: self, modifier: PaddingModifier(insets: insets))
    }

    /// Draw a one-cell box-drawing border around the view (default
    /// `.rounded`), adding one cell per drawn edge to the view's footprint.
    /// Apply `.padding()` inside the border to keep content off the frame.
    ///
    /// - Parameters:
    ///   - style: the box-drawing glyph set.
    ///   - color: colour for the frame glyphs. `nil` inherits the surrounding
    ///     foreground. Pass a colour to state the frame separately from its
    ///     content — a dim box around bright text, or a focus ring that
    ///     brightens without tinting what it encloses, neither of which an
    ///     inherited foreground can express.
    ///   - edges: which sides to draw. The default is the full ring; a subset
    ///     insets only the sides it draws, so `.leading` is a one-column rail
    ///     that costs one column.
    ///
    /// ```swift
    /// Text(body).border(.heavy, color: focused ? .cyan : .gray, edges: .leading)
    /// ```
    public func border(
        _ style: BorderStyle = .rounded,
        color: Color? = nil,
        edges: BorderEdges = .all
    ) -> ModifiedView<Self, BorderModifier> {
        ModifiedView(content: self, modifier: BorderModifier(style: style, color: color, edges: edges))
    }

    /// Fix the view's size in cells on either or both axes; content larger
    /// than the frame is clipped, smaller content is placed by `alignment`.
    ///
    /// - Parameters:
    ///   - width: exact width in cells; nil leaves the axis to the layout.
    ///   - height: exact height in cells; nil leaves the axis to the layout.
    ///   - alignment: where the content sits inside the frame when
    ///     the frame is the larger of the two. `.topLeading` by default, as
    ///     everywhere else in this framework — SwiftUI centres, and changing
    ///     that here would move every view already written against a frame.
    public func frame(width: Int? = nil, height: Int? = nil,
                      alignment: Alignment = .topLeading) -> ModifiedView<Self, FrameModifier> {
        ModifiedView(content: self, modifier: FrameModifier(
            width: width, height: height, alignment: alignment
        ))
    }

    /// Constrain the view's size in cells with min/max bounds instead of
    /// exact values. `.frame(maxWidth: .infinity)` opts the view into flex
    /// distribution along that axis — the terminal idiom for "take the
    /// remaining space"; integer literals give fixed bounds
    /// (`.frame(maxWidth: 40)`). `nil` leaves that constraint to the layout,
    /// and `alignment` places content when the resolved frame is larger.
    public func frame(minWidth: FrameDimension? = nil, maxWidth: FrameDimension? = nil,
                      minHeight: FrameDimension? = nil, maxHeight: FrameDimension? = nil,
                      alignment: Alignment = .topLeading) -> ModifiedView<Self, FrameModifier> {
        ModifiedView(content: self, modifier: FrameModifier(
            width: nil, height: nil,
            minWidth: minWidth, maxWidth: maxWidth,
            minHeight: minHeight, maxHeight: maxHeight,
            alignment: alignment
        ))
    }

    /// Give the view an explicit identity.
    ///
    /// A different value from one body run to the next makes this a new
    /// view, as in SwiftUI. The old one leaves as an `if` branch that
    /// switches away does: `onDisappear` runs for every view in it, innermost
    /// first, its tasks are cancelled, and keyboard focus inside it is given
    /// up. The new one is built from scratch: its `@TerminalState` starts at
    /// its initial values, its `onAppear` runs, and its `.task` starts.
    ///
    /// ```swift
    /// // Each new document starts its editor over: no leftover scroll
    /// // offset, selection or draft.
    /// Editor(document: document)
    ///     .id(document.url)
    /// ```
    ///
    /// The id applies to the view it is called on. Modifiers written after
    /// it belong to the view around it, and are kept: in
    /// `Row().id(key).onAppear { … }` that `onAppear` does not run again.
    ///
    /// The same id updates the view in place, so tagging each row with its
    /// own key, as `.scrollPosition(id:)` needs, costs nothing. An id made
    /// new on every body run, such as `UUID()`, rebuilds the view on every
    /// body run.
    public func id<ID: Hashable>(_ id: ID) -> ModifiedView<Self, IDModifier> {
        ModifiedView(content: self, modifier: IDModifier(id: AnyHashable(id)))
    }
}
