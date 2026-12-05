/// One tab of a ``TabView``: the label its bar shows and the pane shown
/// while it is selected.
///
/// A tab is chosen by a value, as in SwiftUI: the `value:` it is made
/// with, or a `.tag(_:)` on it. In a ``ForEach``, its element's id is its
/// value unless it has one of its own.
///
/// ```swift
/// TabView(selection: $mailbox) {
///     Tab("Inbox", value: Mailbox.inbox) { InboxView() }
///     Tab("Sent") { SentView() }.tag(Mailbox.sent)
///     ForEach(folders) { folder in
///         Tab(folder.name) { FolderView(folder) }
///     }
/// }
/// ```
///
/// A tab is a view so that `.tag(_:)` and ``ForEach`` take it, but it
/// means something only inside a ``TabView``'s block, where ``TabBuilder``
/// collects it. Anywhere else it draws its pane.
public struct Tab<Content: TerminalView>: TerminalView {
    /// The text shown in the tab bar. Rendered with one cell of padding
    /// each side; its width counts toward tab-bar overflow.
    public let label: String
    /// The pane shown while this tab is selected.
    public let content: Content
    /// The value that selects this tab, when it was made with one.
    let value: AnyHashable?

    /// Creates a tab for a ``TabView`` block.
    ///
    /// - Parameters:
    ///   - label: the tab-bar text. Keep it short — long labels push
    ///     siblings into overflow (`<` / `>`) sooner.
    ///   - content: the pane to show while this tab is selected.
    public init(_ label: String, @TerminalViewBuilder content: () -> Content) {
        self.label = label
        self.content = content()
        self.value = nil
    }

    /// Creates a tab that a ``TabView``'s selection chooses by `value`, as
    /// SwiftUI's `Tab(_:value:content:)` is.
    ///
    /// - Parameters:
    ///   - label: the tab-bar text.
    ///   - value: the selection's value while this tab is selected.
    ///   - content: the pane to show while this tab is selected.
    public init<Value: Hashable>(_ label: String, value: Value, @TerminalViewBuilder content: () -> Content) {
        self.label = label
        self.content = content()
        self.value = AnyHashable(value)
    }

    @_documentation(visibility: internal)
    public var body: some TerminalView { content }
}

/// Storage for a type-erased tab — extracts the label
/// and keeps the content as an existential for graph integration.
///
/// Exists because a `TabView`'s tabs hold heterogeneous content types;
/// erasing each ``Tab`` to a descriptor lets ``TabBuilder`` collect them
/// into one flat array. Normally produced by the builder: tabs made from a
/// runtime collection are a ``ForEach`` of ``Tab``s. A descriptor made
/// directly has no value, so a selection of values passes it over.
public struct TabDescriptor {
    /// The text shown in the tab bar.
    public let label: String
    /// The tab's pane, type-erased for storage alongside other tabs.
    public let content: any TerminalView
    /// The value that selects the tab — its `value:`, its tag or, in a
    /// ``ForEach``, its element's id — or nil for a tab with none.
    let tag: AnyHashable?
    /// Where the tab was written, which keeps its pane's state while tabs
    /// before it come and go.
    let key: BuilderItemKey

    /// Creates a type-erased descriptor directly — the escape hatch for
    /// assembling tabs outside a builder block.
    ///
    /// - Parameters:
    ///   - label: the tab-bar text.
    ///   - content: the pane to show while this tab is selected.
    public init(label: String, content: any TerminalView) {
        self.init(label: label, content: content, tag: nil, key: BuilderItemKey(path: [], element: nil))
    }

    init(label: String, content: any TerminalView, tag: AnyHashable?, key: BuilderItemKey) {
        self.label = label
        self.content = content
        self.tag = tag
        self.key = key
    }

    /// `tab`, chosen by `tag` if it has one and by its own value otherwise;
    /// `element` is its ``ForEach`` element's id.
    init<C: TerminalView>(_ tab: Tab<C>, tag: AnyHashable? = nil, element: AnyHashable? = nil) {
        self.init(label: tab.label, content: tab.content, tag: tag ?? tab.value,
                  key: BuilderItemKey(path: [], element: element))
    }

    /// The same tab, written at `position` of the block around it.
    func placed(at position: Int) -> TabDescriptor {
        TabDescriptor(label: label, content: content, tag: tag,
                      key: BuilderItemKey(path: [position] + key.path, element: key.element))
    }
}

/// Result builder that collects a ``TabView``'s ``Tab``s into a flat
/// array of ``TabDescriptor``s. Accepts tabs of differing content types in
/// one block — the erasure happens here, per expression — tagged or not,
/// in `if`, `else` and ``ForEach``.
@resultBuilder
public struct TabBuilder {
    /// Concatenates the block's per-expression descriptor lists in source
    /// order, noting each one's place in the block.
    public static func buildBlock(_ tabs: [TabDescriptor]...) -> [TabDescriptor] {
        tabs.enumerated().flatMap { position, written in written.map { $0.placed(at: position) } }
    }

    /// The tabs of an `if` without an `else`, while its condition holds.
    public static func buildOptional(_ tabs: [TabDescriptor]?) -> [TabDescriptor] {
        (tabs ?? []).map { $0.placed(at: 0) }
    }

    /// The tabs of an `if` whose condition holds.
    public static func buildEither(first tabs: [TabDescriptor]) -> [TabDescriptor] {
        tabs.map { $0.placed(at: 0) }
    }

    /// The tabs of an `else`.
    public static func buildEither(second tabs: [TabDescriptor]) -> [TabDescriptor] {
        tabs.map { $0.placed(at: 1) }
    }

    /// Accepts an already-erased ``TabDescriptor`` expression.
    public static func buildExpression(_ tab: TabDescriptor) -> [TabDescriptor] {
        [tab]
    }

    /// Accepts a typed ``Tab`` expression, erasing its content here so
    /// tabs of different content types coexist in one block.
    public static func buildExpression<C: TerminalView>(_ tab: Tab<C>) -> [TabDescriptor] {
        [TabDescriptor(tab)]
    }

    /// Accepts a tab with a `.tag(_:)`, which selects it.
    public static func buildExpression<Tag: Hashable, C: TerminalView>(
        _ tab: TaggedView<Tag, Tab<C>>
    ) -> [TabDescriptor] {
        [TabDescriptor(tab.content, tag: AnyHashable(tab.tag))]
    }

    /// Accepts a ``ForEach`` of tabs: a tab for each element, selected by
    /// its value if it was made with one and by its element's id otherwise.
    public static func buildExpression<Data, C: TerminalView>(_ tabs: ForEach<Data, Tab<C>>) -> [TabDescriptor] {
        tabs.data.map { element in
            let tab = tabs.content(element)
            let id = tabs.rowID(element)
            return TabDescriptor(tab, tag: tab.value ?? id, element: id)
        }
    }

    /// Accepts a ``ForEach`` of tagged tabs: a tab for each element,
    /// selected by its tag rather than its element's id.
    public static func buildExpression<Data, Tag: Hashable, C: TerminalView>(
        _ tabs: ForEach<Data, TaggedView<Tag, Tab<C>>>
    ) -> [TabDescriptor] {
        tabs.data.map { element in
            let tagged = tabs.content(element)
            return TabDescriptor(tagged.content, tag: AnyHashable(tagged.tag), element: tabs.rowID(element))
        }
    }
}

/// A tabbed container that shows a horizontal tab bar with switchable content panes.
///
/// Features:
/// - Tab bar with active tab highlighted (bold + underline) and inactive tabs dimmed
/// - Keyboard navigation: left/right arrows when tab bar is focused,
///   Home/End for first/last, digit keys 1-9 (plain or with Ctrl)
/// - Mouse: click on any tab label to switch
/// - Overflow indicators (< >) when tabs exceed available width; the
///   selected tab stays visible, centered among what fits
///
/// The tab bar occupies one terminal row, a ``Divider`` sits beneath it,
/// and the selected pane fills the rest of the container. Only the
/// selected pane exists in the layout graph — switching tabs rebuilds the
/// content subtree, so inactive panes cost nothing per frame, and a pane's
/// `@TerminalState` starts again when its tab is chosen again. Reach for
/// `TabView` when panes are alternatives sharing one region; use
/// ``SplitView`` when they should be visible side by side.
///
/// With no selection, the tab view keeps its own, starting at the first
/// tab:
/// ```swift
/// TabView {
///     Tab("First") { Text("first page content") }
///     Tab("Second") { Text("second page content") }
///     Tab("Third") { Text("third page content") }
/// }
/// ```
///
/// A selection names a tab by value, as SwiftUI's does: a tab's `value:`,
/// its `.tag(_:)`, or in a ``ForEach`` its element's id. Tabs come and go
/// with `if` and `else`, and the selection stays on its tab when one
/// before it leaves:
/// ```swift
/// @TerminalState var mailbox = Mailbox.inbox
/// TabView(selection: $mailbox) {
///     Tab("Inbox", value: Mailbox.inbox) { InboxView() }
///     if showsDrafts {
///         Tab("Drafts", value: Mailbox.drafts) { DraftsView() }
///     }
///     Tab("Sent", value: Mailbox.sent) { SentView() }
/// }
/// ```
///
/// A tab with no value of the selection's type is drawn in the bar but
/// passed over by the arrows, the digits and the mouse, as an untagged row
/// of a ``List`` is. While the selection names no tab, the first tab it
/// can name is shown, and the selection is left as it is.
public struct TabView: TerminalView {
    let tabs: [TabDescriptor]
    /// How an app's binding reads and writes the selection; nil while the
    /// tab view keeps its own.
    let selection: TabSelection?

    /// The selection the tab view keeps when given none: where the chosen
    /// tab was written, so it stays chosen as tabs before it come and go.
    @TerminalState var ownedSelection: BuilderItemKey? = nil

    /// Create a TabView that keeps its own selection, starting at the first
    /// tab.
    ///
    /// - Parameter content: the tabs, declared with ``Tab`` (or raw
    ///   ``TabDescriptor`` values), in bar order.
    public init(@TabBuilder content: () -> [TabDescriptor]) {
        self.tabs = content()
        self.selection = nil
    }

    /// Create a TabView whose selection names a tab by value.
    ///
    /// - Parameters:
    ///   - selection: the selected tab's value: its `value:`, its
    ///     `.tag(_:)` or, in a ``ForEach``, its element's id. Tabs with no
    ///     value of this type cannot be selected.
    ///   - content: the tabs, in bar order.
    public init<SelectionValue: Hashable>(
        selection: Binding<SelectionValue>,
        @TabBuilder content: () -> [TabDescriptor]
    ) {
        self.tabs = content()
        self.selection = .value(selection)
    }

    /// Create a TabView whose selection is an `Int`.
    ///
    /// - Parameters:
    ///   - selection: when any tab has an `Int` value, the selected tab's
    ///     value, as for any other type. Otherwise the selected tab's
    ///     index, counted from 0; out-of-range values are clamped when
    ///     read, so a stale index cannot crash after tabs change count.
    ///   - content: the tabs, in bar order.
    public init(selection: Binding<Int>, @TabBuilder content: () -> [TabDescriptor]) {
        let tabs = content()
        self.tabs = tabs
        self.selection = tabs.contains { $0.tag?.base is Int } ? .value(selection) : .index(selection)
    }

    @_documentation(visibility: internal)
    public var body: some TerminalView {
        let tabs = tabs
        let selection = selection ?? .key($ownedSelection)
        let selectable = tabs.map(selection.accepts)
        let shown = selection.position(tabs) ?? selectable.firstIndex(of: true) ?? 0

        VStack {
            TabBar(
                tabs: tabs,
                selected: shown,
                selectable: selectable,
                onSelect: { index in selection.choose(tabs[index], index) }
            )

            Divider()

            // Keyed by where the tab was written, so two tabs whose panes
            // are of one type do not share a pane's state, and the pane
            // shown keeps its state while tabs before it come and go.
            if !tabs.isEmpty {
                _TabContentRelay(view: tabs[shown].content)
                    .id(tabs[shown].key)
            }
        }
    }
}

/// How a ``TabView`` reads and writes the tab chosen: by value through an
/// app's binding, by index through an `Int` binding of untagged tabs, or
/// by place in its own state.
struct TabSelection {
    /// The position of the tab the selection names, or nil when it names
    /// none of them.
    let position: ([TabDescriptor]) -> Int?
    /// Whether the selection can name a tab.
    let accepts: (TabDescriptor) -> Bool
    /// Makes the tab at a position the selection.
    let choose: (TabDescriptor, Int) -> Void

    static func value<Value: Hashable>(_ binding: Binding<Value>) -> TabSelection {
        TabSelection(
            position: { tabs in
                let current = binding.get()
                // An untagged tab never matches, not even a nil optional.
                return tabs.firstIndex { ($0.tag?.base as? Value) == current }
            },
            accepts: { $0.tag?.base is Value },
            choose: { tab, _ in
                if let value = tab.tag?.base as? Value { binding.set(value) }
            })
    }

    static func index(_ binding: Binding<Int>) -> TabSelection {
        TabSelection(
            position: { tabs in tabs.isEmpty ? nil : max(0, min(tabs.count - 1, binding.get())) },
            accepts: { _ in true },
            choose: { _, position in binding.set(position) })
    }

    static func key(_ binding: Binding<BuilderItemKey?>) -> TabSelection {
        TabSelection(
            position: { tabs in binding.get().flatMap { key in tabs.firstIndex { $0.key == key } } },
            accepts: { _ in true },
            choose: { tab, _ in binding.set(tab.key) })
    }
}

// MARK: - Tab Bar (internal composite view)

/// The horizontal tab bar — renders labels, handles focus/click/keyboard.
/// Separated as its own view so GeometryReader scoping works correctly.
struct TabBar: TerminalView {
    let tabs: [TabDescriptor]
    let selected: Int
    /// Whether each tab can be chosen; the rest are drawn and passed over.
    let selectable: [Bool]
    let onSelect: (Int) -> Void

    @TerminalEnvironment(\.theme) private var theme

    var body: some TerminalView {
        let theme = theme
        WidthReader { width in
            let layout = Self.layout(tabs: tabs, selected: selected, availableWidth: width)

            HStack {
                if layout.hasLeftOverflow {
                    Text(TextSpan("< ", foreground: theme.foregroundMuted))
                }
                Text(spans: Self.spans(tabs: tabs, selected: selected, layout: layout, theme: theme))
                if layout.hasRightOverflow {
                    Text(TextSpan(" >", foreground: theme.foregroundMuted))
                }
                Spacer()
            }
            .focusable()
            .onClick { relX, _ in
                for region in layout.hitRegions where relX >= region.startX && relX < region.endX {
                    if selectable[region.tabIndex] { onSelect(region.tabIndex) }
                    return
                }
            }
            .onKeyPress { event in
                Self.handleKeyPress(
                    event: event,
                    selected: selected,
                    selectable: selectable,
                    onSelect: onSelect
                )
            }
        }
        // The reader exists to learn the bar's WIDTH; the bar is one row by
        // declaration. Without this bound, a GeometryReader's stack-flex
        // greediness makes the bar the flexible child of TabView's column
        // and every tab's content gets shoved to the bottom.
        .frame(height: 1)
    }

    // MARK: - Tab Bar Layout

    static let separator = " | "
    static let separatorWidth = separator.count
    /// `"< "` or `" >"`.
    static let overflowMarkerWidth = 2

    /// Which tabs fit, and where each can be clicked.
    struct Layout {
        let visible: Range<Int>
        let hitRegions: [HitRegion]
        let hasLeftOverflow: Bool
        let hasRightOverflow: Bool
    }

    struct HitRegion {
        let startX: Int
        let endX: Int
        let tabIndex: Int
    }

    /// Every tab when they all fit; otherwise as many as fit around the
    /// selected one, with a marker on each side that has more.
    static func layout(tabs: [TabDescriptor], selected: Int, availableWidth: Int) -> Layout {
        // Each label is drawn with a cell of padding either side. Measured in
        // cells: a label of wide characters counted by characters put every
        // tab after it short of where it is drawn.
        let labelWidths = tabs.map { $0.label.displayWidth + 2 }
        let totalWidth = labelWidths.reduce(0, +) + max(0, tabs.count - 1) * separatorWidth

        let visible = totalWidth <= availableWidth
            ? 0..<tabs.count
            : visibleAround(selected, labelWidths: labelWidths, availableWidth: availableWidth)
        let hasLeft = visible.lowerBound > 0
        let hasRight = visible.upperBound < tabs.count

        var hitRegions: [HitRegion] = []
        var x = hasLeft ? overflowMarkerWidth : 0
        for index in visible {
            hitRegions.append(HitRegion(startX: x, endX: x + labelWidths[index], tabIndex: index))
            x += labelWidths[index] + separatorWidth
        }
        return Layout(visible: visible, hitRegions: hitRegions, hasLeftOverflow: hasLeft, hasRightOverflow: hasRight)
    }

    /// The tabs that fit `availableWidth` around `selected`, growing right
    /// first and then left, leaving room for a marker on each side that
    /// still has more.
    static func visibleAround(_ selected: Int, labelWidths: [Int], availableWidth: Int) -> Range<Int> {
        let tabCount = labelWidths.count
        var firstVisible = selected
        var lastVisible = selected
        var widthUsed = labelWidths[selected]

        while lastVisible < tabCount - 1 {
            let nextWidth = separatorWidth + labelWidths[lastVisible + 1]
            let leftOverhead = firstVisible > 0 ? overflowMarkerWidth : 0
            let rightOverhead = (lastVisible + 1 < tabCount - 1) ? overflowMarkerWidth : 0
            guard widthUsed + nextWidth + leftOverhead + rightOverhead <= availableWidth else { break }
            lastVisible += 1
            widthUsed += nextWidth
        }
        while firstVisible > 0 {
            let previousWidth = separatorWidth + labelWidths[firstVisible - 1]
            let leftOverhead = (firstVisible - 1 > 0) ? overflowMarkerWidth : 0
            let rightOverhead = lastVisible < tabCount - 1 ? overflowMarkerWidth : 0
            guard widthUsed + previousWidth + leftOverhead + rightOverhead <= availableWidth else { break }
            firstVisible -= 1
            widthUsed += previousWidth
        }
        return firstVisible..<(lastVisible + 1)
    }

    /// The visible labels, separated: the selected one in the theme's
    /// emphasis, the rest receding into its muted step.
    static func spans(tabs: [TabDescriptor], selected: Int, layout: Layout, theme: any Theme) -> [TextSpan] {
        var spans: [TextSpan] = []
        for index in layout.visible {
            let label = " \(tabs[index].label) "
            spans.append(index == selected
                ? TextSpan(label, foreground: theme.foregroundEmphasis, bold: true, underline: true)
                : TextSpan(label, foreground: theme.foregroundMuted))
            if index < layout.visible.upperBound - 1 {
                spans.append(TextSpan(separator, foreground: theme.separator))
            }
        }
        return spans
    }

    // MARK: - Keyboard Navigation

    static func handleKeyPress(
        event: KeyEvent,
        selected: Int,
        selectable: [Bool],
        onSelect: (Int) -> Void
    ) -> KeyEventResult {
        guard !event.isModifiedNavigation else { return .ignored }
        let choosable = selectable.indices.filter { selectable[$0] }

        let target: Int?
        switch event.key {
        case .left: target = choosable.last { $0 < selected }
        case .right: target = choosable.first { $0 > selected }
        case .home: target = choosable.first
        case .end: target = choosable.last
        // A digit names a tab by its place in the bar, plain or with Ctrl.
        case .character(let character):
            guard let digit = character.wholeNumberValue, (1...9).contains(digit) else { return .ignored }
            target = choosable.contains(digit - 1) ? digit - 1 : nil
        default: target = nil
        }
        guard let target else { return .ignored }
        onSelect(target)
        return .handled
    }
}

// MARK: - Tab Content Relay

/// A primitive view that bridges type-erased tab content into the attribute graph.
/// Behaves as a VStack with a single child — the graph constructs/updates
/// the wrapped existential view through `_GraphVStack` conformance.
///
/// When the selected tab changes, the graph detects the child type mismatch
/// during `updateLayoutChildren` and rebuilds the subtree.
struct _TabContentRelay: TerminalView {
    let view: any TerminalView

    var body: Never { fatalError() }
}

extension _TabContentRelay: _GraphVStack {
    func graphChildren() -> [Any] {
        [view]
    }
}
