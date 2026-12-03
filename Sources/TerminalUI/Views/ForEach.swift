/// Renders a view for each element of a collection.
///
/// Each row is identified by an id, and keeps its graph node — and any state
/// hanging off it — matched by that id, not by position: a row whose element
/// moves takes its `@TerminalState` with it, and one inserted above leaves the
/// rest as they were. `ForEach` adds no chrome of its own; rows stack
/// according to the enclosing ``VStack``/``HStack``. It renders *every*
/// element; for large collections that need scrolling and selection, reach
/// for ``List``, which virtualizes to the visible window.
///
/// The forms are SwiftUI's:
///
/// ```swift
/// ForEach(items) { item in Text(item.name) }           // Identifiable elements
/// ForEach(names, id: \.self) { name in Text(name) }    // an id key path
/// ForEach(0..<count) { index in Text("\(index)") }     // a range of Int
/// ForEach($items) { $item in                           // a binding to each element
///     TextInput(text: $item.name)
/// }
/// ```
///
/// Two elements with the same id are both drawn, each keeping its own row in
/// order; give elements distinct ids for their state to follow them.
public struct ForEach<Data: RandomAccessCollection, Content: TerminalView>: TerminalView {
    /// The collection driving the rows.
    public let data: Data
    /// Builds the row view for one element.
    public let content: (Data.Element) -> Content
    /// The identity of an element's row. A closure rather than a key path so
    /// every form keys a row with one call, as the `Identifiable` form always
    /// has.
    let rowID: (Data.Element) -> AnyHashable

    /// Creates rows from an `Identifiable` collection.
    ///
    /// - Parameters:
    ///   - data: Collection whose elements' `id`s provide row identity.
    ///   - content: Row builder, called per element on each update.
    public init(_ data: Data, @TerminalViewBuilder content: @escaping (Data.Element) -> Content)
        where Data.Element: Identifiable
    {
        self.data = data
        self.content = content
        self.rowID = { AnyHashable($0.id) }
    }

    /// Creates rows keyed by the value at an id key path — for elements that
    /// are not `Identifiable`, such as strings or numbers (`id: \.self`), or
    /// whose natural key is another property.
    ///
    /// - Parameters:
    ///   - data: Collection to iterate.
    ///   - id: Key path to a `Hashable` value providing row identity.
    ///   - content: Row builder, called per element on each update.
    public init<ID: Hashable>(
        _ data: Data,
        id: KeyPath<Data.Element, ID>,
        @TerminalViewBuilder content: @escaping (Data.Element) -> Content
    ) {
        self.data = data
        self.content = content
        self.rowID = { AnyHashable($0[keyPath: id]) }
    }

    /// Creates a row for each number in a range, keyed by the number.
    ///
    /// ```swift
    /// ForEach(0..<3) { index in Text("row \(index)") }
    /// ```
    ///
    /// - Parameters:
    ///   - data: The numbers to draw a row for.
    ///   - content: Row builder, called per number on each update.
    public init(_ data: Range<Int>, @TerminalViewBuilder content: @escaping (Int) -> Content)
        where Data == Range<Int>
    {
        self.init(data, id: \.self, content: content)
    }

    /// Creates a row for each element of a bound collection, handing the row
    /// a binding to its element, so a row can edit its element in place.
    ///
    /// ```swift
    /// ForEach($tasks) { $task in
    ///     Toggle(task.title, isOn: $task.isDone)
    /// }
    /// ```
    ///
    /// - Parameters:
    ///   - data: Binding to the collection; its `Identifiable` elements' `id`s
    ///     provide row identity.
    ///   - content: Row builder, called per element on each update.
    public init<Elements: MutableCollection & RandomAccessCollection>(
        _ data: Binding<Elements>,
        @TerminalViewBuilder content: @escaping (Binding<Elements.Element>) -> Content
    ) where Data == [Binding<Elements.Element>], Elements.Element: Identifiable {
        self.init(data, id: \.id, content: content)
    }

    /// Creates a row for each element of a bound collection, keyed by the
    /// value at an id key path, handing the row a binding to its element.
    ///
    /// A binding finds its element by id — where the element was when the
    /// rows were built or, if it has moved since, wherever it is now — so one
    /// held past an update still edits the element it was made for. Once that
    /// element has left the collection, the binding reads it as last seen and
    /// drops its writes.
    ///
    /// - Parameters:
    ///   - data: Binding to the collection to iterate.
    ///   - id: Key path to a `Hashable` value providing row identity.
    ///   - content: Row builder, called per element on each update.
    public init<Elements: MutableCollection & RandomAccessCollection, ID: Hashable>(
        _ data: Binding<Elements>,
        id: KeyPath<Elements.Element, ID>,
        @TerminalViewBuilder content: @escaping (Binding<Elements.Element>) -> Content
    ) where Data == [Binding<Elements.Element>] {
        let elements = data.wrappedValue
        self.data = elements.indices.map { index in
            elementBinding(in: data, at: index, element: elements[index], id: id)
        }
        self.content = content
        self.rowID = { AnyHashable($0.wrappedValue[keyPath: id]) }
    }

    @_documentation(visibility: internal)
    public var body: Never { fatalError() }
}

/// A binding to the element `id` names in `collection`, which was at `index`
/// when the binding was made. It looks there first, so while the collection
/// holds still a read or a write costs one comparison, and searches by id
/// once a change has moved the element. It never subscripts out of bounds: a
/// row may hold the binding after its element is removed.
private func elementBinding<Elements: MutableCollection & RandomAccessCollection, ID: Hashable>(
    in collection: Binding<Elements>,
    at index: Elements.Index,
    element: Elements.Element,
    id keyPath: KeyPath<Elements.Element, ID>
) -> Binding<Elements.Element> {
    let id = element[keyPath: keyPath]
    var lastSeen = element
    func locate(in elements: Elements) -> Elements.Index? {
        if index >= elements.startIndex, index < elements.endIndex, elements[index][keyPath: keyPath] == id {
            return index
        }
        return elements.firstIndex { $0[keyPath: keyPath] == id }
    }
    return Binding(
        get: {
            let elements = collection.wrappedValue
            if let found = locate(in: elements) {
                lastSeen = elements[found]
            }
            return lastSeen
        },
        set: { newValue in
            var elements = collection.wrappedValue
            guard let found = locate(in: elements) else { return }
            elements[found] = newValue
            lastSeen = newValue
            collection.wrappedValue = elements
        }
    )
}

/// ``ForEach`` keyed by an id key path, as a type of its own.
///
/// `ForEach(data, id:)` is the same view under SwiftUI's name, and the one to
/// write; this type stays so that code written against it keeps compiling.
///
/// ```swift
/// ForEachWithID(names, id: \.self) { name in
///     Text(name)
/// }
/// ```
public struct ForEachWithID<Data: RandomAccessCollection, ID: Hashable, Content: TerminalView>: TerminalView {
    /// The collection driving the rows.
    public let data: Data
    /// Key path extracting each element's stable identity.
    public let idKeyPath: KeyPath<Data.Element, ID>
    /// Builds the row view for one element.
    public let content: (Data.Element) -> Content

    /// Creates rows keyed by an explicit id key path.
    ///
    /// - Parameters:
    ///   - data: Collection to iterate.
    ///   - id: Key path to a `Hashable` value providing row identity.
    ///   - content: Row builder, called per element on each update.
    public init(
        _ data: Data,
        id: KeyPath<Data.Element, ID>,
        @TerminalViewBuilder content: @escaping (Data.Element) -> Content
    ) {
        self.data = data
        self.idKeyPath = id
        self.content = content
    }

    /// The ``ForEach`` this stands for, which the graph builds.
    var forEach: ForEach<Data, Content> {
        ForEach(data, id: idKeyPath, content: content)
    }

    @_documentation(visibility: internal)
    public var body: Never { fatalError() }
}
