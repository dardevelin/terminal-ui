import Observation

/// A scrollable, selectable list of rows with keyboard and mouse navigation.
///
/// Renders one row per element with a `▸` cursor on the selected row, plus
/// gray `▲ N more` / `▼ N more` indicator lines when content extends past
/// the viewport. A row may be any number of lines tall — wrapped text, a
/// title over a detail — and is measured at the width the list is laid out
/// at. Rows are drawn whole while they fit; one taller than the whole list
/// is drawn from its top and cut off. Rendering is virtualized — only the
/// rows around the visible window are materialized, so a 100k-row list
/// costs the same as a 20-row one. A row scrolled out of view leaves, its
/// `onDisappear` run and its `.task` cancelled, and scrolled back it appears
/// afresh, as in SwiftUI. A row keeps its state and its running work when
/// rows are inserted above it. Arrows, PageUp/PageDown (by the rows
/// drawn), Home/End move the selection; clicking any line of a row selects
/// it. With a selection binding whose value is `nil`, Down selects the first
/// row and Up the last. Without a selection binding these keys scroll the
/// window instead. Either way the list is one Tab stop, as SwiftUI's is.
/// Modified navigation keys are left to enclosing handlers.
///
/// The forms are SwiftUI's. Rows come from a collection, as above, or are
/// written out in a view builder, static views and ``ForEach``es mixed —
/// each view one row, each element of a `ForEach` one row, through `if`,
/// `else` and ``Group``. A written-out row is selected by its `.tag(_:)`,
/// and a `ForEach`'s row by its element's id unless it carries a tag of its
/// own; a row with no value of the selection's type, such as a heading,
/// is drawn but passed over by the arrows and the mouse.
///
/// A selection may be a `Set`, for a list whose reader picks several rows,
/// as on macOS: an arrow, PageUp/PageDown or Home/End moves the cursor and
/// selects that row alone, and with Shift extends the selection from the
/// row it started at; a click selects one row, Ctrl+click adds or removes
/// one — Ctrl standing in for ⌘, which terminals do not report — and
/// Shift+click extends, where the terminal passes Shift+click on. For a
/// reader at the keyboard, the cursor moves apart from the selection with
/// Ctrl+arrow, and Space adds or removes the row under it, as in a Windows
/// or GTK list. The cursor is the `▸`; selected rows are filled with the
/// theme's `backgroundSelected`.
///
/// Sizing: with an explicit `visibleCount` the list takes at most that many
/// lines (the budget includes the indicator lines) and composes cheaply in
/// nested layouts. Without it, the list sizes to whatever height its
/// container gives it — which also makes it greedy in stack layout, the way
/// any size-reading view has to be.
///
/// Siblings: ``Table`` for column-aligned rows, selectable or not; ``TreeView``
/// when rows nest and expand/collapse; ``ForEach`` when you just need rows
/// with no scrolling or selection.
///
/// ```swift
/// // Bindings bridge to an @Observable model, as the example apps wire them:
/// List(state.processes,
///      selection: Binding(get: { state.selectedProcessID },
///                         set: { state.selectedProcessID = $0 }),
///      scroll: Binding(get: { state.processListScroll },
///                      set: { state.processListScroll = $0 }),
///      visibleCount: 25) { proc in
///     Text(proc.name).foreground(proc.cpu > 80 ? .red : .default)
/// }
///
/// // Rows written out, a heading among them, several to pick:
/// List(selection: $chosenFiles) {
///     Text("Staged").bold()
///     ForEach(staged) { file in Text(file.path) }
///     Text("README.md").tag(readme.id)
/// }
/// ```
public struct List<Data: RandomAccessCollection, Content: TerminalView>: TerminalView
    where Data.Element: Identifiable
{
    /// The collection driving the rows.
    public let data: Data
    /// Two-way selected-element ID of a list that selects one row. `nil`
    /// for a list that selects none — it still scrolls but draws no cursor —
    /// and for one given a `Set` to select several rows into.
    public let selection: Binding<Data.Element.ID?>?
    /// Two-way scroll offset (index of the first visible row). Pass a
    /// binding to persist scroll position across parent rebuilds or to
    /// drive it programmatically; `nil` lets the list manage it internally.
    public let scroll: Binding<Int>?
    /// Height budget in lines, the `▲`/`▼` indicator lines included.
    /// `nil` (default) fits to container height; set to pin the height
    /// cheaply for nested layouts.
    public let visibleCount: Int?
    /// Builds the row view for one element.
    public let content: (Data.Element) -> Content
    /// How rows are chosen — none, one or several — whichever form made
    /// the list.
    let choice: ListChoice<Data.Element>

    /// Creates a list over an `Identifiable` collection.
    ///
    /// - Parameters:
    ///   - data: Rows, identified by `Element.ID`.
    ///   - selection: Selected-element ID binding; `nil` scrolls without selection.
    ///   - scroll: First-visible-row binding; `nil` for internal management.
    ///   - visibleCount: Total height budget in lines, including the
    ///     `▲`/`▼` indicator lines; `nil` fits to the container.
    ///   - content: Row builder, called only for the rows in and beside the
    ///     visible window.
    public init(
        _ data: Data,
        selection: Binding<Data.Element.ID?>? = nil,
        scroll: Binding<Int>? = nil,
        visibleCount: Int? = nil,
        @TerminalViewBuilder content: @escaping (Data.Element) -> Content
    ) {
        self.init(data: data, selection: selection,
                  choice: selection.map { ListChoice(one: $0, in: data) } ?? .none,
                  scroll: scroll, visibleCount: visibleCount, content: content)
    }

    /// Creates a list over an `Identifiable` collection whose reader can
    /// select several rows.
    ///
    /// An arrow moves the cursor and selects that row alone, Shift+arrow
    /// extends the selection, Ctrl+arrow moves the cursor alone and Space
    /// adds or removes the row under it; a click selects one row,
    /// Ctrl+click adds or removes one and Shift+click extends.
    ///
    /// ```swift
    /// List(files, selection: $chosen) { file in Text(file.path) }
    /// ```
    ///
    /// - Parameters:
    ///   - data: Rows, identified by `Element.ID`.
    ///   - selection: The IDs of the selected elements.
    ///   - scroll: First-visible-row binding; `nil` for internal management.
    ///   - visibleCount: Total height budget in lines, including the
    ///     `▲`/`▼` indicator lines; `nil` fits to the container.
    ///   - content: Row builder, called only for the rows in and beside the
    ///     visible window.
    public init(
        _ data: Data,
        selection: Binding<Set<Data.Element.ID>>,
        scroll: Binding<Int>? = nil,
        visibleCount: Int? = nil,
        @TerminalViewBuilder content: @escaping (Data.Element) -> Content
    ) {
        self.init(data: data, selection: nil, choice: ListChoice(several: selection, in: data),
                  scroll: scroll, visibleCount: visibleCount, content: content)
    }

    init(
        data: Data,
        selection: Binding<Data.Element.ID?>?,
        choice: ListChoice<Data.Element>,
        scroll: Binding<Int>?,
        visibleCount: Int?,
        content: @escaping (Data.Element) -> Content
    ) {
        self.data = data
        self.selection = selection
        self.choice = choice
        self.scroll = scroll
        self.visibleCount = visibleCount
        self.content = content
    }

    @TerminalEnvironment(\.theme) private var theme
    /// The offset a list given no `scroll` binding keeps for itself, so its
    /// window stays where it was between frames instead of being worked out
    /// from the top each time.
    @TerminalState private var ownScroll = 0
    /// The selected index the window last moved to show. The window follows
    /// the selection only when it changes, so the wheel can scroll the list
    /// without the next frame pulling it back to where the selection is.
    @TerminalState private var followedSelection: Int? = nil
    /// Where the keyboard is in a list that selects several rows, by the
    /// value its row stands for, so it stays on its row as rows come and go
    /// around it.
    @TerminalState private var cursor: AnyHashable? = nil
    /// The row a Shift-extended selection runs from: the last row an arrow,
    /// a click or Space chose.
    @TerminalState private var anchor: AnyHashable? = nil
    /// What was selected apart from the anchor's row when it was chosen.
    /// Shift keeps these and replaces only the range, so moving back toward
    /// the anchor gives up the rows it leaves.
    @TerminalState private var keptOutsideRange: Set<AnyHashable> = []

    @_documentation(visibility: internal)
    public var body: some TerminalView {
        // Projected here, in `body`: inside the window's closures they would
        // capture whichever node the layout pass happened to be building.
        let scroll = self.scroll ?? $ownScroll
        let followed = $followedSelection
        let keyboard = ListKeyboard(cursor: $cursor, anchor: $anchor, kept: $keptOutsideRange)
        // An explicit `visibleCount` is a declared size: the list is that
        // many lines and measures as such. Only a size-driven list is told
        // its height — which also makes it greedy in stack layout, the way a
        // size-reading view has to be.
        //
        // Empty, it is still one Tab stop, as SwiftUI's is: a list whose
        // rows arrive later — read from disk, from git — is focused when its
        // screen opens, and focus is there when they come.
        if data.isEmpty {
            if visibleCount != nil {
                _EmptyPlaceholder().focusable()
            } else {
                GeometryReader { _ in _EmptyPlaceholder().focusable() }
            }
        } else {
            window(scroll: scroll, followed: followed, keyboard: keyboard, theme: theme)
        }
    }

    /// The list's rows, chosen in the layout pass by how tall each is at the
    /// width the list is laid out at.
    private func window(scroll: Binding<Int>, followed: Binding<Int?>, keyboard: ListKeyboard,
                        theme: any Theme) -> _ListWindow {
        // `data` is a RandomAccessCollection, so `.count` and offset
        // indexing are O(1); finding the selection walks only as far as it.
        let total = data.count
        let selected = choice.read()
        let cursorIndex = self.cursorIndex(keyboard: keyboard, selected: selected)
        let focusIndex = cursorIndex ?? 0
        return _ListWindow(
            declaredLines: visibleCount,
            rowCount: total,
            choose: { lines, height in
                // A selection that moved brings the window to it; one that
                // did not leaves the window wherever the wheel put it.
                RowWindowing.window(total: total, lines: lines, offset: scroll.get(),
                                    following: followed.get() != focusIndex ? focusIndex : nil,
                                    height: height)
            },
            draw: { window, rows in
                renderList(window, rows: rows, selected: selected, cursorIndex: cursorIndex,
                           scroll: scroll, keyboard: keyboard, theme: theme)
            },
            relocate: { keys, earlier in
                RowWindowing.rows(holding: keys, heldAt: earlier, total: total) { row in
                    AnyHashable(element(at: row).id)
                }
            },
            settle: { window in
                // Written only when it moved: a write notifies its observers
                // whether or not the value changed, and an unconditional one
                // redrew an idle list every frame.
                let readOffset = scroll.get()
                let readFollowed = followed.get()
                let offsetMoved = readOffset != window.offset
                let followMoved = readFollowed != focusIndex
                guard offsetMoved || followMoved else { return nil }
                return {
                    if offsetMoved, scroll.get() == readOffset { scroll.set(window.offset) }
                    if followMoved, followed.get() == readFollowed { followed.set(focusIndex) }
                }
            })
    }

    private func element(at absoluteIndex: Int) -> Data.Element {
        data[data.index(data.startIndex, offsetBy: absoluteIndex)]
    }

    /// The value the row at `index` stands for in the selection, or nil for
    /// a row that cannot be selected.
    private func value(at index: Int) -> AnyHashable? {
        choice.value(element(at: index))
    }

    /// The row the keyboard is on: the selected row of a list that selects
    /// one, and the cursor of one that selects several — until a key or a
    /// click places it, the first selected row.
    private func cursorIndex(keyboard: ListKeyboard, selected: Set<AnyHashable>) -> Int? {
        switch choice.mode {
        case .none:
            return nil
        case .single:
            return selected.first.flatMap(choice.index)
        case .multiple:
            if let placed = keyboard.cursor.get().flatMap(choice.index) { return placed }
            guard !selected.isEmpty else { return nil }
            return (0..<data.count).first { index in value(at: index).map(selected.contains) ?? false }
        }
    }

    /// The first row from `start` on, by `step`, that can be selected.
    private func selectableRow(from start: Int, step: Int) -> Int? {
        var index = start
        while index >= 0, index < data.count {
            if choice.everyRowSelectable || value(at: index) != nil { return index }
            index += step
        }
        return nil
    }

    /// Where `key` takes the keyboard from the row at `current`, a page
    /// being `page` rows; nil for a key that moves nothing, or a list with
    /// no row to move to. With no current row, Down starts at the first row
    /// and Up at the last.
    private func destination(of key: Key, from current: Int?, page: Int) -> Int? {
        let last = data.count - 1
        switch key {
        case .up:
            return current.map { selectableRow(from: $0 - 1, step: -1) ?? $0 }
                ?? selectableRow(from: last, step: -1)
        case .down:
            return current.map { selectableRow(from: $0 + 1, step: 1) ?? $0 }
                ?? selectableRow(from: 0, step: 1)
        case .pageUp:
            let start = max(0, (current ?? 0) - page)
            return selectableRow(from: start, step: -1) ?? selectableRow(from: start, step: 1)
        case .pageDown:
            let start = min(last, (current ?? 0) + page)
            return selectableRow(from: start, step: 1) ?? selectableRow(from: start, step: -1)
        case .home:
            return selectableRow(from: 0, step: 1)
        case .end:
            return selectableRow(from: last, step: -1)
        default:
            return nil
        }
    }

    private func renderList(_ window: RowWindow, rows: [Int], selected: Set<AnyHashable>,
                            cursorIndex: Int?, scroll: Binding<Int>, keyboard: ListKeyboard,
                            theme: any Theme) -> any TerminalView {
        // Only the rows asked for are materialized — the window, and the
        // rows around it the graph measures — whatever the list's length.
        let fillsSelected = choice.mode == .multiple
        let items = rows.map { index in
            let element = element(at: index)
            let isSelected = choice.value(element).map(selected.contains) ?? false
            return ListItem(index: index, element: element, isCursor: index == cursorIndex,
                            isFilled: fillsSelected && isSelected)
        }
        // The offset this window was drawn from. Until it is written back,
        // the binding still holds what it was worked out from, and the wheel
        // starts from where the rows are drawn instead.
        let drawnFrom = scroll.get()
        let wheel = WheelStart()
        func startOffset() -> Int {
            !wheel.moved && scroll.get() == drawnFrom ? window.offset : scroll.get()
        }
        /// Moves the window's first row to `next`, if that moves it.
        func scrollWindow(to next: Int) -> Bool {
            guard next != startOffset() else { return false }
            wheel.moved = true
            scroll.set(next)
            return true
        }

        return VStack {
            if window.showsUp {
                Text("  ▲ \(window.hiddenAbove) more")
                    .foreground(theme.foregroundMuted)
            }

            ForEach(items) { item in
                HStack {
                    Text(item.isCursor ? ListRowMarker.selected : ListRowMarker.unselected)
                        .foreground(item.isCursor ? theme.accent : theme.foregroundMuted)
                    content(item.element)
                }
                .foreground(item.isCursor || item.isFilled ? theme.foregroundEmphasis : theme.foreground)
                .background(orInherit: item.isFilled ? theme.backgroundSelected : nil)
                // Each row takes its own clicks, so a row is found by where
                // it is drawn rather than by counting lines from the top: a
                // row may be several lines tall. A tap rather than `onClick`
                // for the modifiers held, which choose among several rows.
                .gesture(rowTap { press in click(row: item.index, modifiers: press.modifiers, keyboard: keyboard) })
            }

            if window.showsDown {
                Text("  ▼ \(window.hiddenBelow) more")
                    .foreground(theme.foregroundMuted)
            }
        }
        .focusable()
        // The wheel scrolls the window and leaves the selection alone, as a
        // list under a trackpad does; the arrows move the selection, or the
        // window when there is none.
        .onScrollWheel { step in
            let current = startOffset()
            switch step.key {
            case .up: return scrollWindow(to: max(0, current - 1))
            case .down: return scrollWindow(to: max(current, min(window.wheelLimit, current + 1)))
            default: return false
            }
        }
        .onKeyPress { [data] event in
            let page = max(1, window.shown)
            switch choice.mode {
            case .none:
                guard !event.isModifiedNavigation else { return .ignored }
                let current = startOffset()
                let next: Int
                switch event.key {
                case .up: next = max(0, current - 1)
                case .down: next = max(current, min(window.wheelLimit, current + 1))
                case .pageUp: next = max(0, current - page)
                case .pageDown: next = max(current, min(window.wheelLimit, current + page))
                case .home: next = 0
                // Row heights beyond the window are unknown; layout clamps
                // this to the first row of the final full window.
                case .end: next = window.reachesEnd ? current : data.count - 1
                default: return .ignored
                }
                return scrollWindow(to: next) ? .handled : .ignored
            case .single:
                // Read again, not taken from the frame: keys that arrive
                // between frames each move from where the last one left it.
                guard !event.isModifiedNavigation,
                      let row = destination(of: event.key,
                                            from: choice.read().first.flatMap(choice.index), page: page),
                      let value = value(at: row)
                else { return .ignored }
                choice.write([value])
                return .handled
            case .multiple:
                return press(event, page: page, keyboard: keyboard)
            }
        }
    }

    /// A tap on a row, taking every left click whatever is held, and handing
    /// `action` the press.
    private func rowTap(_ action: @escaping (PointerPress) -> Void) -> TapGesture {
        var tap = TapGesture()
        tap.action = action
        return tap
    }

    /// A click on the row at `row`: it selects that row, or in a list that
    /// selects several, Ctrl adds or removes it and Shift extends to it.
    private func click(row: Int, modifiers: KeyModifiers, keyboard: ListKeyboard) {
        guard let value = value(at: row) else { return }
        switch choice.mode {
        case .none:
            return
        case .single:
            choice.write([value])
        case .multiple:
            if modifiers.contains(.shift) {
                extend(to: row, keyboard: keyboard)
            } else if modifiers.contains(.ctrl) {
                toggle(row: row, keyboard: keyboard)
            } else {
                selectOnly(row: row, keyboard: keyboard)
            }
        }
    }

    /// A key in a list that selects several rows. The plain navigation keys
    /// select one row, as macOS's list does; Shift extends, as there; Ctrl
    /// moves only the cursor and Space toggles the row under it, as a
    /// Windows or GTK list does. Alt, and Shift with Ctrl, are left to
    /// enclosing handlers.
    private func press(_ event: KeyEvent, page: Int, keyboard: ListKeyboard) -> KeyEventResult {
        let current = cursorIndex(keyboard: keyboard, selected: choice.read())
        if case .character(" ") = event.key, event.modifiers.isEmpty {
            guard let row = current ?? selectableRow(from: 0, step: 1) else { return .ignored }
            toggle(row: row, keyboard: keyboard)
            return .handled
        }
        guard [[], .shift, .ctrl].contains(event.modifiers),
              let row = destination(of: event.key, from: current, page: page)
        else { return .ignored }
        switch event.modifiers {
        case .shift: extend(to: row, keyboard: keyboard)
        case .ctrl: keyboard.cursor.set(value(at: row))
        default: selectOnly(row: row, keyboard: keyboard)
        }
        return .handled
    }

    private func selectOnly(row: Int, keyboard: ListKeyboard) {
        guard let value = value(at: row) else { return }
        choice.write([value])
        keyboard.cursor.set(value)
        keyboard.anchor.set(value)
        keyboard.kept.set([])
    }

    private func toggle(row: Int, keyboard: ListKeyboard) {
        guard let value = value(at: row) else { return }
        var selected = choice.read()
        if selected.remove(value) == nil { selected.insert(value) }
        choice.write(selected)
        keyboard.cursor.set(value)
        keyboard.anchor.set(value)
        keyboard.kept.set(selected.subtracting([value]))
    }

    /// Selects every row from the anchor to `row`, keeping what was
    /// selected outside that range when the anchor was chosen — those of it
    /// still selected, should the app have cleared some since.
    private func extend(to row: Int, keyboard: ListKeyboard) {
        guard let value = value(at: row) else { return }
        let selected = choice.read()
        let anchorRow = keyboard.anchor.get().flatMap(choice.index)
            ?? cursorIndex(keyboard: keyboard, selected: selected)
            ?? row
        let range = (min(anchorRow, row)...max(anchorRow, row)).compactMap(self.value(at:))
        choice.write(keyboard.kept.get().intersection(selected).union(range))
        keyboard.cursor.set(value)
        keyboard.anchor.set(self.value(at: anchorRow))
    }
}

/// Where the keyboard is in a list that selects several rows: the cursor,
/// the anchor a Shift-extended range runs from, and what that range keeps.
struct ListKeyboard {
    let cursor: Binding<AnyHashable?>
    let anchor: Binding<AnyHashable?>
    let kept: Binding<Set<AnyHashable>>
}

/// How a ``List``'s rows are chosen: not at all, one at a time or several,
/// whichever form made the list.
///
/// A row stands for a value in the selection — an element's id, a row's
/// tag — kept as `AnyHashable`, so one list type serves a collection's ids
/// and a builder's tags of any type. Finding a value's row is the one walk
/// a list makes past its window, so the collection forms find it by their
/// own id type, unboxed.
struct ListChoice<Element> {
    enum Mode {
        case none
        case single
        case multiple
    }

    let mode: Mode
    /// The value `element` stands for, or nil for a row that cannot be
    /// selected.
    let value: (Element) -> AnyHashable?
    /// Whether every row has a value, as a collection's do: then moving
    /// needs no search for a row that can take the cursor.
    let everyRowSelectable: Bool
    /// The offset of the row standing for a value, walking only as far as
    /// it.
    let index: (AnyHashable) -> Int?
    /// What is selected: at most one value for a list that selects one.
    let read: () -> Set<AnyHashable>
    /// Selects these values; a list that selects one is only ever handed one.
    let write: (Set<AnyHashable>) -> Void

    static var none: ListChoice {
        ListChoice(mode: .none, value: { _ in nil }, everyRowSelectable: false,
                   index: { _ in nil }, read: { [] }, write: { _ in })
    }
}

extension ListChoice where Element: Identifiable {
    /// One row of `data` at a time, by its element's id.
    init<Data: RandomAccessCollection>(one binding: Binding<Element.ID?>, in data: Data)
        where Data.Element == Element
    {
        self.init(mode: .single, value: { AnyHashable($0.id) }, everyRowSelectable: true,
                  index: Self.index(in: data),
                  read: { binding.get().map { [AnyHashable($0)] } ?? [] },
                  write: { values in binding.set(values.first.flatMap { $0 as? Element.ID }) })
    }

    /// Any number of rows of `data`, by their elements' ids.
    init<Data: RandomAccessCollection>(several binding: Binding<Set<Element.ID>>, in data: Data)
        where Data.Element == Element
    {
        self.init(mode: .multiple, value: { AnyHashable($0.id) }, everyRowSelectable: true,
                  index: Self.index(in: data),
                  read: { Set(binding.get().map { AnyHashable($0) }) },
                  write: { values in binding.set(Set(values.compactMap { $0 as? Element.ID })) })
    }

    private static func index<Data: RandomAccessCollection>(in data: Data) -> (AnyHashable) -> Int?
        where Data.Element == Element
    {
        { wanted in
            guard let id = wanted as? Element.ID,
                  let found = data.firstIndex(where: { $0.id == id }) else { return nil }
            return data.distance(from: data.startIndex, to: found)
        }
    }
}

/// Whether a wheel handler has moved its list since the window it belongs
/// to was drawn — after that, the binding holds where it put the list.
final class WheelStart {
    var moved = false
}

struct ListItem<Element: Identifiable>: Identifiable {
    let index: Int
    let element: Element
    /// The row the keyboard is on, drawn with the `▸`.
    let isCursor: Bool
    /// A selected row of a list that selects several, filled to tell it
    /// from the cursor.
    let isFilled: Bool
    var id: Element.ID { element.id }
}

/// What a ``List`` draws before each row: the cursor on the selected row,
/// blanks as wide on the others. A view that lines up with a list's rows —
/// a ``Table``'s header over them — is pushed past ``width``.
enum ListRowMarker {
    static let selected = "▸ "
    static let unselected = String(repeating: " ", count: width)
    static var width: Int { selected.displayWidth }
}
