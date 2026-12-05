/// A view that scrolls its content along one axis or both.
///
/// Measures inner content at unlimited size along the scroll axes, then
/// clips to the available viewport. Scroll offset auto-adjusts to keep the
/// keyboard-focused child visible (scroll-to-focused).
///
/// The viewport is whatever rect the parent hands the scroll view — in
/// practice you carve a fixed window with `.frame(height:)` (or let it
/// fill the container) and content beyond it is clipped to whole cells.
/// Edge glyphs advertise clipped content in each direction; hide them with
/// `showsIndicators: false`, or with `.scrollIndicators(.hidden)` around it.
///
/// `ScrollView([.horizontal, .vertical])` lays its content out at its
/// natural size — no line wraps at the viewport's width — and scrolls it
/// either way: ←/→ and a sideways wheel move it across, ↑/↓, the wheel,
/// PageUp/PageDown and Home/End move it down. Each axis that overflows
/// gets a bar in a row or column of its own, and the corner where two
/// bars meet stays blank. A position, an anchor, focus and the
/// visibility report all work on both axes.
///
/// Four ways the offset moves:
/// - **Focus.** Tabbing to a focusable descendant outside the viewport
///   scrolls it into view automatically — nothing to opt into.
/// - **Direct keys.** When the content has no focusable descendants there
///   is nothing for Tab to land on; add `.scrollable()` so the scroll
///   view itself takes focus and arrows / PageUp / PageDown / Home / End
///   drive the offset. Only unmodified keys: Shift+↓ and the like go on to
///   the app's own handlers.
/// - **Programmatic.** `.scrollPosition(id:anchor:)` binds the offset to
///   the `.id(_:)` of a descendant, both ways, without touching keyboard
///   focus.
/// - **Anchored.** `.defaultScrollAnchor(.bottom)` opens on the end and
///   follows it as content grows, while the reader leaves it there — a chat
///   transcript's tail.
///
/// Prefer ``List`` when rows need selection and a row cursor; `ScrollView`
/// is for free-form content that merely overflows.
///
/// Usage (vertical window, keyboard-scrollable):
/// ```swift
/// ScrollView(.vertical) {
///     VStack {
///         ForEach(0..<20) { row in
///             Text("row \(row)")
///         }
///     }
/// }
/// .scrollable()
/// .frame(height: 6)
/// ```
public struct ScrollView<Content: TerminalView>: TerminalView {
    /// The axes this view scrolls along; an axis left out clips.
    public let axes: Axis.Set
    /// Whether the view draws its scrollbars and edge markers. `false`
    /// hides them whatever `.scrollIndicators(_:)` around it says; `true`
    /// leaves the choice to that modifier.
    public let showsIndicators: Bool
    /// The content measured at unlimited size along the scroll axes.
    public let content: Content

    /// Creates a scroll view over overflowing content.
    ///
    /// - Parameters:
    ///   - axes: the axes it scrolls along, `.vertical` by default;
    ///     `[.horizontal, .vertical]` scrolls both ways.
    ///   - showsIndicators: whether it draws its scrollbars, `true` by
    ///     default. `false` gives their row and column to the content.
    ///   - content: the scrollable content. Give it focusable descendants,
    ///     or pair the scroll view with `.scrollable()`, so keyboard users
    ///     can reach what's past the first viewport.
    public init(_ axes: Axis.Set = .vertical, showsIndicators: Bool = true,
                @TerminalViewBuilder content: () -> Content) {
        self.axes = axes
        self.showsIndicators = showsIndicators
        self.content = content()
    }

    @_documentation(visibility: internal)
    public var body: Never { fatalError() }
}

/// The axes a scroll view scrolls along — the same set as ``Axis/Set``,
/// under the name it had when a scroll view took one axis. Prefer
/// `Axis.Set`, SwiftUI's spelling.
public typealias ScrollAxis = Axis.Set

/// Whether the framework paints the small edge glyphs that tell the user
/// "there is more content in this direction." Default `.visible` — the user
/// gets affordance out of the box. Hide per-view via `.scrollIndicators(.hidden)`.
public enum ScrollIndicatorVisibility: Sendable, Equatable {
    /// Paint the edge glyphs where clipped content exists. The default.
    case visible
    /// Never paint edge glyphs; the viewport shows content only.
    case hidden
}

/// The glyphs a `ScrollView` draws its scrollbar with.
///
/// Colour is not part of the style: the thumb and the edge markers take the
/// theme's ``Theme/borderActive`` — the bar sits where a container's border
/// would, and the thumb is its active part — and the track its
/// ``Theme/separator``. A theme therefore restyles every scrollbar along with
/// everything else; the style decides shape only.
///
/// Every glyph must be one cell wide; the bar occupies a single column (or
/// row) and a wide glyph would push into the content beside it.
///
/// ```swift
/// MyApp().scrollbarStyle(.hairline)     // app-wide
///
/// ScrollView { … }
///     .scrollbarStyle(ScrollbarStyle(verticalTrack: " ", verticalThumb: "▐",
///                                    horizontalTrack: " ", horizontalThumb: "▄",
///                                    edgeMarkers: nil))
/// ```
public struct ScrollbarStyle: Sendable, Equatable {
    /// Fills the vertical bar's column where the viewport is not.
    public var verticalTrack: Character
    /// Marks the viewport's position and extent in the vertical bar.
    public var verticalThumb: Character
    /// Fills the horizontal bar's row where the viewport is not.
    public var horizontalTrack: Character
    /// Marks the viewport's position and extent in the horizontal bar.
    public var horizontalThumb: Character
    /// Glyphs drawn at an edge the content continues past, or `nil` to draw
    /// none and let the thumb's position say it alone.
    public var edgeMarkers: ScrollEdgeMarkers?

    /// Creates a glyph set for both axes.
    public init(verticalTrack: Character, verticalThumb: Character,
                horizontalTrack: Character, horizontalThumb: Character,
                edgeMarkers: ScrollEdgeMarkers? = .arrows) {
        self.verticalTrack = verticalTrack
        self.verticalThumb = verticalThumb
        self.horizontalTrack = horizontalTrack
        self.horizontalThumb = horizontalThumb
        self.edgeMarkers = edgeMarkers
    }

    /// A light line with a heavy line for the thumb, and arrows at any edge
    /// with more beyond it — present without competing with the content
    /// beside it. The default.
    public static let thin = ScrollbarStyle(verticalTrack: "│", verticalThumb: "┃",
                                            horizontalTrack: "─", horizontalThumb: "━")

    /// A full block for the thumb, for when the bar must be found at a glance.
    public static let block = ScrollbarStyle(verticalTrack: "│", verticalThumb: "█",
                                             horizontalTrack: "─", horizontalThumb: "█")

    /// One light line for track and thumb alike, and no edge markers: the
    /// quietest bar there is. The thumb is told apart by colour alone, so pair
    /// it with a theme whose ``Theme/borderActive`` stands clear of its
    /// ``Theme/separator``.
    public static let hairline = ScrollbarStyle(verticalTrack: "│", verticalThumb: "│",
                                                horizontalTrack: "─", horizontalThumb: "─",
                                                edgeMarkers: nil)
}

/// The glyphs a scrollbar draws at an edge its content continues past.
public struct ScrollEdgeMarkers: Sendable, Equatable {
    /// Content continues above the viewport.
    public var up: Character
    /// Content continues below the viewport.
    public var down: Character
    /// Content continues before the viewport's leading edge.
    public var left: Character
    /// Content continues past the viewport's trailing edge.
    public var right: Character

    /// Creates a marker set; each glyph must be one cell wide.
    public init(up: Character, down: Character, left: Character, right: Character) {
        self.up = up
        self.down = down
        self.left = left
        self.right = right
    }

    /// Solid triangles pointing the way the content continues. The default.
    public static let arrows = ScrollEdgeMarkers(up: "▲", down: "▼", left: "◀", right: "▶")
}

/// Type-erased identifier carried through the environment by
/// `.scrollPosition(id:)` to point an enclosing `ScrollView` at a
/// `.id(_:)`-tagged descendant. Exists as a Sendable wrapper because
/// `EnvironmentValues` itself is `Sendable` and bare `AnyHashable?`
/// is only conditionally Sendable on its inner type.
///
/// The framework relies on the same MainActor runtime invariant as
/// the rest of `EnvironmentValues` — env values are read during body
/// evaluation, which happens on the main actor. The `@unchecked`
/// marker formalises that contract for the type-system without
/// changing runtime behaviour.
public struct ScrollTargetID: Equatable, @unchecked Sendable {
    /// The erased `.id(_:)` value of the descendant to keep visible.
    public let id: AnyHashable

    /// Wraps any `Hashable` identifier for transport through the
    /// environment.
    public init<ID: Hashable>(_ id: ID) {
        self.id = AnyHashable(id)
    }

    /// Equal when the wrapped identifiers are, by `AnyHashable`'s rules:
    /// an `Int` 3 and a `String` "3" are different targets.
    public static func == (lhs: ScrollTargetID, rhs: ScrollTargetID) -> Bool {
        lhs.id == rhs.id
    }
}

/// A `.scrollPosition(id:anchor:)` binding, erased so it can travel through
/// the environment to the scroll view it positions.
///
/// `@unchecked Sendable` on the same footing as ``ScrollTargetID``: the
/// binding is read and written on the main actor, by the render loop.
public struct ScrollPositionBinding: @unchecked Sendable {
    let get: () -> AnyHashable?
    let set: (AnyHashable?) -> Void
    /// Where in the viewport the identified view is placed, and which view
    /// a scroll reports: the one at this point. `nil` scrolls only as far as
    /// it takes to bring the view into sight, and reports the view at the top.
    let anchor: Alignment?

    init<ID: Hashable>(_ binding: Binding<ID?>, anchor: Alignment?) {
        get = { binding.get().map { AnyHashable($0) } }
        set = { binding.set($0?.base as? ID) }
        self.anchor = anchor
    }
}

/// What `.onScrollTargetVisibilityChange(idType:threshold:_:)` asks of an
/// enclosing `ScrollView`: the share of a tagged view that counts as seen,
/// and who to tell.
public struct ScrollTargetVisibility: @unchecked Sendable {
    let threshold: Double
    let report: ([AnyHashable]) -> Void

    init<ID: Hashable>(idType: ID.Type, threshold: Double, action: @escaping ([ID]) -> Void) {
        self.threshold = threshold
        report = { ids in action(ids.compactMap { $0.base as? ID }) }
    }
}

extension TerminalView {
    /// Show or hide the scroll-indicator glyphs on enclosed `ScrollView`s.
    public func scrollIndicators(_ visibility: ScrollIndicatorVisibility)
        -> ModifiedView<Self, EnvironmentModifier<ScrollIndicatorVisibility>> {
        environment(\.scrollIndicators, visibility)
    }

    /// Set the glyphs enclosed `ScrollView`s draw their scrollbars with.
    /// Colour comes from the theme; see ``ScrollbarStyle``.
    public func scrollbarStyle(_ style: ScrollbarStyle)
        -> ModifiedView<Self, EnvironmentModifier<ScrollbarStyle>> {
        environment(\.scrollbarStyle, style)
    }

    /// Open enclosed `ScrollView`s at `anchor`, and keep them there as their
    /// content changes size for as long as the reader leaves them there.
    ///
    /// `.bottom` is a chat transcript's tail: the view opens on the latest
    /// entry and follows new ones in. Scroll away and it stays where it was
    /// left while entries keep arriving; scroll back to the end and it
    /// follows again. Only the anchor's position along the scroll axes
    /// counts — `.bottom`, `.bottomLeading` and `.bottomTrailing` are the
    /// same anchor to a vertical scroll view, while one that scrolls both
    /// ways opens `.bottomTrailing` on the end of its last line. Pass `nil`
    /// to clear an inherited anchor.
    ///
    /// SwiftUI parity: `View.defaultScrollAnchor(_:)` (iOS 17+ / macOS 14+),
    /// with `Alignment` standing in for `UnitPoint`: a cell grid scrolls by
    /// whole rows, so the edges and the middle are the positions there are.
    public func defaultScrollAnchor(_ anchor: Alignment?)
        -> ModifiedView<Self, EnvironmentModifier<Alignment?>> {
        environment(\.scrollAnchor, anchor)
    }

    /// Bind an enclosing `ScrollView`'s position to the `.id(_:)` of the view
    /// in it, both ways.
    ///
    /// Set the binding and the scroll view brings that view into sight — at
    /// `anchor`, or by the least movement that shows it when `anchor` is
    /// `nil`. Scroll it, by wheel, key or scrollbar, and the binding is set
    /// to the id of the view now at the anchor (the top, or the top-leading
    /// corner of a view that scrolls both ways, without one). The
    /// view is moved only when the bound id changes, so a reader is free to
    /// scroll away from it, and setting it again brings it back.
    ///
    /// Keep the position apart from a selection: a reader's scroll writes to
    /// it. To keep a moving selection in sight, set the position whenever the
    /// selection changes. To follow a transcript's tail, use
    /// ``defaultScrollAnchor(_:)``.
    ///
    /// SwiftUI parity: `View.scrollPosition(id:anchor:)` (iOS 17+ / macOS
    /// 14+), with `Alignment` standing in for `UnitPoint`.
    public func scrollPosition<ID: Hashable>(id: Binding<ID?>, anchor: Alignment? = nil)
        -> ModifiedView<Self, EnvironmentModifier<ScrollPositionBinding?>> {
        environment(\.scrollPosition, ScrollPositionBinding(id, anchor: anchor))
    }

    /// Call `action` with the `.id(_:)` of every view in an enclosing
    /// `ScrollView` that the reader can see, whenever that set changes: as
    /// the view scrolls, resizes, or its content grows. A view counts as seen
    /// once `threshold` of it is inside the viewport, half by default. Ids
    /// arrive in content order, and only those of type `ID`.
    ///
    /// Reported once a frame is drawn, so the offset a tail anchor or a
    /// position binding settled on is the one reported. What `action` sets
    /// is drawn in the next frame.
    ///
    /// SwiftUI parity: `View.onScrollTargetVisibilityChange(idType:threshold:_:)`
    /// (iOS 18+ / macOS 15+), with `.id(_:)` marking the targets in place of
    /// `scrollTargetLayout()`.
    public func onScrollTargetVisibilityChange<ID: Hashable>(
        idType: ID.Type, threshold: Double = 0.5, _ action: @escaping ([ID]) -> Void
    ) -> ModifiedView<Self, EnvironmentModifier<ScrollTargetVisibility?>> {
        environment(\.scrollTargetVisibility,
                    ScrollTargetVisibility(idType: idType, threshold: threshold, action: action))
    }

    /// Scroll an enclosing `ScrollView` so the descendant tagged with
    /// `.id(id)` stays visible. Independent of keyboard focus — the
    /// runtime adjusts the ScrollView's offset on every render so the
    /// targeted node sits inside the viewport.
    ///
    /// SwiftUI parity: `View.scrollPosition(id:)` (iOS 17+ / macOS 14+).
    /// HIG basis: *"Avoid changing focus without user interaction"* —
    /// `.scrollPosition` moves the viewport, NOT focus, so an
    /// app-driven autoscroll (chat tail, jump-to-bookmark) doesn't
    /// surprise the keyboard-focus location.
    ///
    /// Pass `nil` to clear an inherited target.
    @available(*, deprecated, message: """
        Re-applied every frame, so a reader cannot scroll away from the view. \
        Bind the position with scrollPosition(id:anchor:) and a Binding, or \
        follow a tail with defaultScrollAnchor(.bottom).
        """)
    public func scrollPosition<ID: Hashable>(id: ID?)
        -> ModifiedView<Self, EnvironmentModifier<ScrollTargetID?>> {
        environment(\.scrollTargetID, id.map { ScrollTargetID($0) })
    }

    /// Configure how `PromptInput` (and any descendant prompt-style
    /// inputs) handle paste. Default — `.claudeCode` shape — collapses
    /// pastes with newlines or over ~200 chars into a `[Pasted text #N
    /// +M lines]` marker. `.inline` keeps the legacy expand-everything
    /// behaviour; `.alwaysPlaceholder` collapses every paste.
    ///
    /// User direction (verbatim 2026-04-27):
    /// > *"by default we opt for claude code approach but otherwise
    /// > we also allow configurable, the user should be able to
    /// > define what they consider the proper trigger easily"*
    public func pasteMode(_ mode: PasteMode)
        -> ModifiedView<Self, EnvironmentModifier<PasteMode>> {
        environment(\.pasteMode, mode)
    }

    /// Show or hide the "paste again to expand" auto-hint row beneath
    /// `PromptInput`s in this subtree. Default `.visible`. Set
    /// `.hidden` to suppress when the hint would crowd the layout
    /// (e.g. status-bar-driven prompts).
    public func pasteHint(_ visibility: PasteHintVisibility)
        -> ModifiedView<Self, EnvironmentModifier<PasteHintVisibility>> {
        environment(\.pasteHint, visibility)
    }

    /// Inject a custom `PromptInputLocalizer` for the descendant
    /// `PromptInput`s. Default English ships via
    /// `DefaultPromptInputLocalizer`; override for other locales or
    /// to customize marker shapes (e.g. emoji-prefixed markers,
    /// per-app branding).
    public func promptInputLocalizer(_ localizer: any PromptInputLocalizer)
        -> ModifiedView<Self, EnvironmentModifier<any PromptInputLocalizer>> {
        environment(\.promptInputLocalizer, localizer)
    }
}
