/// A ``List`` whose rows are written out in a view builder, as SwiftUI's
/// `List { … }` is.
extension List where Data == _ListRows, Content == _ListRow {
    /// Creates a list of the rows a view builder writes out, none of them
    /// selectable: the arrows scroll it.
    ///
    /// Each view is a row, and each element of a ``ForEach`` — whose rows
    /// are built only around the visible window, as a collection's are.
    /// `if`, `else` and ``Group`` contribute the rows inside them.
    ///
    /// ```swift
    /// List {
    ///     Text("Recent").bold()
    ///     ForEach(recent) { file in Text(file.name) }
    /// }
    /// ```
    ///
    /// - Parameters:
    ///   - scroll: First-visible-row binding; `nil` for internal management.
    ///   - visibleCount: Total height budget in lines, including the
    ///     `▲`/`▼` indicator lines; `nil` fits to the container.
    ///   - content: The rows.
    public init<Rows: TerminalView>(
        scroll: Binding<Int>? = nil,
        visibleCount: Int? = nil,
        @TerminalViewBuilder content: () -> Rows
    ) {
        let rows = _ListRows(content(), tagValue: { _ in nil })
        self.init(data: rows, selection: nil, choice: .none,
                  scroll: scroll, visibleCount: visibleCount, content: { $0 })
    }

    /// Creates a list of the rows a view builder writes out, one of which
    /// the reader can select.
    ///
    /// A row is selected by its `.tag(_:)`, and a ``ForEach``'s row by its
    /// element's id, unless it carries a tag of its own — when that tag or
    /// id is a `SelectionValue`. Any other row, a heading say, is drawn but
    /// passed over by the arrows and the mouse, as SwiftUI's untagged rows
    /// are.
    ///
    /// ```swift
    /// List(selection: $theme) {
    ///     Text("Themes").bold()
    ///     Text("Light").tag(ThemeName.light)
    ///     Text("Dark").tag(ThemeName.dark)
    /// }
    /// ```
    ///
    /// - Parameters:
    ///   - selection: The selected row's value.
    ///   - scroll: First-visible-row binding; `nil` for internal management.
    ///   - visibleCount: Total height budget in lines, including the
    ///     `▲`/`▼` indicator lines; `nil` fits to the container.
    ///   - content: The rows.
    public init<SelectionValue: Hashable, Rows: TerminalView>(
        selection: Binding<SelectionValue?>,
        scroll: Binding<Int>? = nil,
        visibleCount: Int? = nil,
        @TerminalViewBuilder content: () -> Rows
    ) {
        let rows = _ListRows(content(), tagValue: { ($0 as? SelectionValue).map { AnyHashable($0) } })
        let choice = ListChoice<_ListRow>(
            mode: .single, value: \.value, everyRowSelectable: false, index: rows.index(ofValue:),
            read: { selection.get().map { [AnyHashable($0)] } ?? [] },
            write: { values in selection.set(values.first.flatMap { $0 as? SelectionValue }) })
        self.init(data: rows, selection: nil, choice: choice,
                  scroll: scroll, visibleCount: visibleCount, content: { $0 })
    }

    /// Creates a list of the rows a view builder writes out, several of
    /// which the reader can select.
    ///
    /// Rows stand for values as in a builder list that selects one — a
    /// row's tag, or a ``ForEach`` row's id — and are chosen as in a
    /// collection's list that selects several:
    /// arrows select one row, Shift extends, Ctrl+arrow moves the cursor
    /// alone and Space adds or removes its row; a click selects one row,
    /// Ctrl+click adds or removes one and Shift+click extends.
    ///
    /// - Parameters:
    ///   - selection: The selected rows' values.
    ///   - scroll: First-visible-row binding; `nil` for internal management.
    ///   - visibleCount: Total height budget in lines, including the
    ///     `▲`/`▼` indicator lines; `nil` fits to the container.
    ///   - content: The rows.
    public init<SelectionValue: Hashable, Rows: TerminalView>(
        selection: Binding<Set<SelectionValue>>,
        scroll: Binding<Int>? = nil,
        visibleCount: Int? = nil,
        @TerminalViewBuilder content: () -> Rows
    ) {
        let rows = _ListRows(content(), tagValue: { ($0 as? SelectionValue).map { AnyHashable($0) } })
        let choice = ListChoice<_ListRow>(
            mode: .multiple, value: \.value, everyRowSelectable: false, index: rows.index(ofValue:),
            read: { Set(selection.get().map { AnyHashable($0) }) },
            write: { values in selection.set(Set(values.compactMap { $0 as? SelectionValue })) })
        self.init(data: rows, selection: nil, choice: choice,
                  scroll: scroll, visibleCount: visibleCount, content: { $0 })
    }
}

/// The rows a ``List``'s view builder writes out, in order.
///
/// Flattened once, as the list is made: each static view is a row, and
/// each ``ForEach`` a run of rows it builds one at a time, when the window
/// asks for that row — so a list of a heading and a hundred thousand
/// elements builds the views of the rows it draws, as a collection's list
/// does.
@_documentation(visibility: internal)
public struct _ListRows: RandomAccessCollection {
    /// The runs of rows, in order: a static view is a run of one.
    let runs: [ListRowRun]
    /// The offset of each run's first row.
    let starts: [Int]

    /// The first row's offset, always 0.
    public var startIndex: Int { 0 }
    /// One past the last row.
    public let endIndex: Int

    /// The row at `position`: its identity, its selection value, and the
    /// view it draws, built when it is drawn.
    public subscript(position: Int) -> _ListRow {
        // The last run starting at or before `position`.
        var low = 0
        var high = runs.count - 1
        while low < high {
            let middle = (low + high + 1) / 2
            if starts[middle] <= position { low = middle } else { high = middle - 1 }
        }
        return runs[low].row(position - starts[low])
    }

    /// The row after `index`.
    public func index(after index: Int) -> Int { index + 1 }
    /// The row before `index`.
    public func index(before index: Int) -> Int { index - 1 }

    /// Flattens `content`, matching tags by `tagValue`: a tag's value in the
    /// selection, or nil for a tag of another type.
    init(_ content: some TerminalView, tagValue: @escaping (Any) -> AnyHashable?) {
        var builder = ListRowsBuilder(tagValue: tagValue)
        builder.add(content, at: [])
        runs = builder.runs
        var starts: [Int] = []
        starts.reserveCapacity(runs.count)
        var total = 0
        for run in runs {
            starts.append(total)
            total += run.count
        }
        self.starts = starts
        endIndex = total
    }

    /// The offset of the row standing for `value`, looking only as far as it.
    func index(ofValue value: AnyHashable) -> Int? {
        for (run, start) in zip(runs, starts) {
            for offset in 0..<run.count where run.value(offset) == value {
                return start + offset
            }
        }
        return nil
    }
}

/// One row of a ``List`` written in a view builder: the view it draws, and
/// the value it stands for in the selection.
@_documentation(visibility: internal)
public struct _ListRow: TerminalView, Identifiable {
    /// Where the row was written — its place in the builder, and its
    /// element's id within a ``ForEach`` — which keeps its state while rows
    /// appear and leave around it.
    public let id: AnyHashable
    /// The row's tag, or its element's id, as a selection value; nil for a
    /// row that cannot be selected.
    let value: AnyHashable?
    /// Builds the row's view, only for a row that is drawn or measured.
    let view: () -> any TerminalView

    @_documentation(visibility: internal)
    public var body: Never { fatalError("a list row is laid out by the graph; body is never called") }
}

extension _ListRow: _GraphVStack {
    // Transparent, as a builder's tuple is: the row is the view written.
    var isStructuralVStack: Bool { true }
    func graphChildren() -> [Any] { [view()] }
}

/// Where an item of builder content was written — a ``List``'s row, a
/// ``TabView``'s tab: the path of block elements and `if` branches to it,
/// and within a ``ForEach``, its element's id. SwiftUI's structural
/// identity: an item keeps its state when an `if` above it shows or hides
/// another.
struct BuilderItemKey: Hashable {
    let path: [Int]
    let element: AnyHashable?
}

/// A run of builder rows: one static view, or a ``ForEach``'s elements.
struct ListRowRun {
    let count: Int
    /// The row at an offset within the run.
    let row: (Int) -> _ListRow
    /// The selection value of the row at an offset, without building its
    /// view unless its tag is in it.
    let value: (Int) -> AnyHashable?
}

/// Walks a list's builder content into runs of rows.
struct ListRowsBuilder {
    let tagValue: (Any) -> AnyHashable?
    var runs: [ListRowRun] = []

    mutating func add(_ view: Any, at path: [Int]) {
        if let source = view as? any _ListRowsSource {
            source.addRows(to: &self, at: path)
            return
        }
        addRow(view, at: path)
    }

    /// Adds `view` as one row, selectable by the tag on it.
    mutating func addRow(_ view: Any, at path: [Int]) {
        let value = tag(of: view).flatMap(tagValue)
        let row = _ListRow(id: AnyHashable(BuilderItemKey(path: path, element: nil)), value: value) {
            // Every value a builder holds is a view; `Any` only because the
            // tuple it came out of is walked by reflection.
            (view as? any TerminalView) ?? EmptyView()
        }
        runs.append(ListRowRun(count: 1, row: { _ in row }, value: { _ in value }))
    }

    /// The tag on `view`, looking through the modifiers applied after it
    /// and any ``AnyView`` around it, as SwiftUI's tags are found.
    func tag(of view: Any) -> (any Hashable)? {
        var current = view
        while true {
            if let tagged = current as? any _TaggedViewProtocol { return tagged.pickerTag }
            if let erased = current as? AnyView {
                current = erased.view
            } else if let modified = current as? any _ModifiedContentSource {
                current = modified.modifiedContent
            } else {
                return nil
            }
        }
    }
}

/// A view that contributes rows of its own to a list's builder content
/// rather than being one row: a builder's tuple, its `if`s, ``Group``, ``AnyView``,
/// ``EmptyView`` and ``ForEach``.
protocol _ListRowsSource {
    func addRows(to builder: inout ListRowsBuilder, at path: [Int])
}

extension TupleView: _ListRowsSource {
    func addRows(to builder: inout ListRowsBuilder, at path: [Int]) {
        for (position, child) in children().enumerated() {
            builder.add(child, at: path + [position])
        }
    }
}

// The rows of what it wraps, when that gives rows of its own; otherwise one
// row that draws the eraser itself, so the row keeps the identity by type
// the eraser gives it anywhere else.
extension AnyView: _ListRowsSource {
    func addRows(to builder: inout ListRowsBuilder, at path: [Int]) {
        if view is any _ListRowsSource {
            builder.add(view, at: path)
        } else {
            builder.addRow(self, at: path)
        }
    }
}

extension ConditionalView: _ListRowsSource {
    func addRows(to builder: inout ListRowsBuilder, at path: [Int]) {
        switch self {
        case .first(let view): builder.add(view, at: path + [0])
        case .second(let view): builder.add(view, at: path + [1])
        }
    }
}

extension Group: _ListRowsSource {
    func addRows(to builder: inout ListRowsBuilder, at path: [Int]) {
        builder.add(content, at: path)
    }
}

extension EmptyView: _ListRowsSource {
    func addRows(to builder: inout ListRowsBuilder, at path: [Int]) {}
}

extension ForEach: _ListRowsSource {
    func addRows(to builder: inout ListRowsBuilder, at path: [Int]) {
        guard !data.isEmpty else { return }
        let data = data
        let content = content
        let rowID = rowID
        let tagValue = builder.tagValue
        func element(at offset: Int) -> Data.Element {
            data[data.index(data.startIndex, offsetBy: offset)]
        }
        // A tag on the rows replaces their ids, as in SwiftUI. Whether they
        // carry one is in the row type, so the rows are built to read it
        // only when they do.
        let tagged = Content.self is any _TaggedViewProtocol.Type
        let value: (Int) -> AnyHashable? = { offset in
            let element = element(at: offset)
            if tagged {
                return (content(element) as? any _TaggedViewProtocol).flatMap { tagValue($0.pickerTag) }
            }
            return tagValue(rowID(element))
        }
        builder.runs.append(ListRowRun(
            count: data.count,
            row: { offset in
                let element = element(at: offset)
                return _ListRow(id: AnyHashable(BuilderItemKey(path: path, element: rowID(element))),
                                value: value(offset)) { content(element) }
            },
            value: value))
    }
}

extension ForEachWithID: _ListRowsSource {
    func addRows(to builder: inout ListRowsBuilder, at path: [Int]) {
        forEach.addRows(to: &builder, at: path)
    }
}
