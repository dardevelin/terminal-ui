import Observation
import Testing
@testable import TerminalUI

// `ForEach` took only `Identifiable` elements, and its key-path form was a
// type of its own, `ForEachWithID`: SwiftUI's `ForEach(names, id: \.self)`,
// `ForEach(0..<count)` and `ForEach($items) { $item in … }` did not compile.
// Every form is `ForEach` now, and each keys its rows by the id it names —
// a row's state follows its element wherever the element moves.

private struct Item: Identifiable, Equatable {
    let id: Int
    var name: String
}

/// Lays out and draws a frame as the runtime does, one string per line with
/// its trailing blanks dropped.
@MainActor
private func render(_ graph: AttributeGraph, width: Int = 20, height: Int) -> [String] {
    var buffer = CellBuffer(width: width, height: height)
    if let root = graph.root {
        let rect = Rect(x: 0, y: 0, width: width, height: height)
        Layout.measureAndPlace(graph: root, in: rect)
        GraphRenderer.render(root, into: &buffer, context: RenderContext(rect: rect))
    }
    return buffer.rowTexts
}

@MainActor
private func structuralRows(in node: AttributeNode) -> [AttributeNode]? {
    if GraphRenderer.isStructuralLayout(node) { return node.children }
    for child in node.children {
        if let found = structuralRows(in: child) { return found }
    }
    return nil
}

@MainActor
private func rows(of graph: AttributeGraph) -> [AttributeNode] {
    graph.root.flatMap(structuralRows(in:)) ?? []
}

/// What each row's state held when its body last ran, and a way to change it.
private final class Counts {
    var seen: [String: Int] = [:]
    var bindings: [String: Binding<Int>] = [:]
}

private struct Counter: TerminalView {
    let key: String
    let counts: Counts
    @TerminalState var count = 0
    var body: some TerminalView {
        counts.seen[key] = count
        counts.bindings[key] = $count
        return Text("\(key) \(count)")
    }
}

private struct Named: TerminalView {
    let names: [String]
    let counts: Counts
    var body: some TerminalView {
        VStack {
            ForEach(names, id: \.self) { name in Counter(key: name, counts: counts) }
        }
    }
}

private struct Plain: TerminalView {
    let names: [String]
    var body: some TerminalView {
        VStack {
            ForEach(names, id: \.self) { Text($0) }
        }
    }
}

private struct Keyed: TerminalView {
    let names: [String]
    var body: some TerminalView {
        VStack {
            ForEachWithID(names, id: \.self) { Text($0) }
        }
    }
}

private struct Counted: TerminalView {
    let range: Range<Int>
    let counts: Counts
    var body: some TerminalView {
        VStack {
            ForEach(range) { number in Counter(key: "\(number)", counts: counts) }
        }
    }
}

private struct Indexed: TerminalView {
    let names: [String]
    var body: some TerminalView {
        VStack {
            ForEach(names.indices, id: \.self) { index in Text("\(index): \(names[index])") }
        }
    }
}

@Observable
private final class Shelf {
    var items: [Item]
    init(_ items: [Item]) { self.items = items }
}

/// The bindings each row was handed, by the element's id when it was built.
private final class Handed {
    var bindings: [Int: Binding<Item>] = [:]
}

private func binding(to shelf: Shelf) -> Binding<[Item]> {
    Binding(get: { shelf.items }, set: { shelf.items = $0 })
}

private struct Editor: TerminalView {
    let shelf: Shelf
    let handed: Handed
    var body: some TerminalView {
        VStack {
            ForEach(binding(to: shelf)) { $item in
                Self.remember($item, in: handed)
                TextInput("", text: $item.name)
            }
        }
    }

    static func remember(_ item: Binding<Item>, in handed: Handed) -> some TerminalView {
        handed.bindings[item.wrappedValue.id] = item
        return EmptyView()
    }
}

private struct NameKeyedEditor: TerminalView {
    let shelf: Shelf
    let handed: Handed
    var body: some TerminalView {
        VStack {
            ForEach(binding(to: shelf), id: \.name) { item in
                Editor.remember(item, in: handed)
                Text(item.wrappedValue.name)
            }
        }
    }
}

@Suite("ForEach takes SwiftUI's forms: an id key path, a range, bindings")
@MainActor
struct ForEachFormsTests {

    // MARK: id key path

    @Test func aKeyPathForEachDrawsEachElement() {
        let graph = AttributeGraph()
        graph.update(from: Plain(names: ["ash", "birch", "cedar"]))
        #expect(render(graph, height: 3) == ["ash", "birch", "cedar"])
    }

    @Test func aRowsStateMovesWithItsIDWhenTheDataIsReordered() {
        let counts = Counts()
        let graph = AttributeGraph()
        graph.update(from: Named(names: ["ash", "birch", "cedar"], counts: counts))
        counts.bindings["birch"]?.wrappedValue = 5
        let before = rows(of: graph)

        graph.update(from: Named(names: ["cedar", "birch", "ash"], counts: counts))

        #expect(counts.seen == ["ash": 0, "birch": 5, "cedar": 0])
        #expect(render(graph, height: 3) == ["cedar 0", "birch 5", "ash 0"])
        let after = rows(of: graph)
        #expect(after[0] === before[2] && after[1] === before[1] && after[2] === before[0])
    }

    @Test func anInsertionAboveARowKeepsItsState() {
        let counts = Counts()
        let graph = AttributeGraph()
        graph.update(from: Named(names: ["birch"], counts: counts))
        counts.bindings["birch"]?.wrappedValue = 3

        graph.update(from: Named(names: ["ash", "birch"], counts: counts))

        #expect(counts.seen == ["ash": 0, "birch": 3])
        #expect(render(graph, height: 2) == ["ash 0", "birch 3"])
    }

    @Test func duplicateIDsDrawEveryRowAsForEachWithIDDoes() {
        let names = ["ash", "ash", "birch"]
        let keyPath = AttributeGraph()
        keyPath.update(from: Plain(names: names))
        let keyed = AttributeGraph()
        keyed.update(from: Keyed(names: names))
        #expect(render(keyPath, height: 3) == ["ash", "ash", "birch"])
        #expect(render(keyPath, height: 3) == render(keyed, height: 3))
        let before = rows(of: keyPath)

        let renderRequested = keyPath.update(from: Plain(names: names))

        #expect(renderRequested)
        #expect(rows(of: keyPath).elementsEqual(before, by: ===), "each duplicate keeps its own node")
    }

    // MARK: ranges

    @Test func aRangeDrawsARowPerNumber() {
        let counts = Counts()
        let graph = AttributeGraph()
        graph.update(from: Counted(range: 0..<3, counts: counts))
        #expect(render(graph, height: 3) == ["0 0", "1 0", "2 0"])
    }

    @Test func aRangesRowsAreKeyedByTheirNumber() {
        let counts = Counts()
        let graph = AttributeGraph()
        graph.update(from: Counted(range: 0..<3, counts: counts))
        counts.bindings["2"]?.wrappedValue = 9

        graph.update(from: Counted(range: 1..<3, counts: counts))

        #expect(render(graph, height: 3) == ["1 0", "2 9", ""])
    }

    @Test func indicesKeyedBySelfDrawEachIndex() {
        let graph = AttributeGraph()
        graph.update(from: Indexed(names: ["ash", "birch"]))
        #expect(render(graph, height: 2) == ["0: ash", "1: birch"])
    }

    // MARK: bindings

    @Test func aBindingRowWritesBackIntoTheCollection() {
        let shelf = Shelf([Item(id: 1, name: "ash"), Item(id: 2, name: "birch")])
        let handed = Handed()
        let graph = AttributeGraph()
        graph.update(from: Editor(shelf: shelf, handed: handed))

        handed.bindings[2]?.wrappedValue.name = "beech"

        #expect(shelf.items == [Item(id: 1, name: "ash"), Item(id: 2, name: "beech")])
    }

    @Test func aBindingRowDrawsAndRedrawsItsElement() {
        let shelf = Shelf([Item(id: 1, name: "ash"), Item(id: 2, name: "birch")])
        let handed = Handed()
        let graph = AttributeGraph()
        graph.update(from: NameKeyedEditor(shelf: shelf, handed: handed))
        #expect(render(graph, height: 2) == ["ash", "birch"])

        shelf.items[0].name = "alder"
        graph.drain()

        #expect(render(graph, height: 2) == ["alder", "birch"])
    }

    @Test func aHeldBindingFollowsItsElementWhenRowsAboveItGo() {
        let shelf = Shelf([Item(id: 1, name: "ash"), Item(id: 2, name: "birch"), Item(id: 3, name: "cedar")])
        let handed = Handed()
        let graph = AttributeGraph()
        graph.update(from: Editor(shelf: shelf, handed: handed))
        let cedar = handed.bindings[3]

        shelf.items.removeFirst()
        cedar?.wrappedValue.name = "cypress"

        #expect(cedar?.wrappedValue.name == "cypress")
        #expect(shelf.items == [Item(id: 2, name: "birch"), Item(id: 3, name: "cypress")])
    }

    @Test func aHeldBindingToARemovedElementNeitherCrashesNorWritesElsewhere() {
        let shelf = Shelf([Item(id: 1, name: "ash"), Item(id: 2, name: "birch")])
        let handed = Handed()
        let graph = AttributeGraph()
        graph.update(from: Editor(shelf: shelf, handed: handed))
        let birch = handed.bindings[2]

        shelf.items.removeLast()
        #expect(birch?.wrappedValue == Item(id: 2, name: "birch"), "reads the element as it was last seen")
        birch?.wrappedValue.name = "beech"

        #expect(shelf.items == [Item(id: 1, name: "ash")])
    }

    @Test func aBindingRowIsKeyedByTheElementsID() {
        let shelf = Shelf([Item(id: 1, name: "ash"), Item(id: 2, name: "birch")])
        let handed = Handed()
        let graph = AttributeGraph()
        graph.update(from: Editor(shelf: shelf, handed: handed))
        let before = rows(of: graph)

        shelf.items.reverse()
        graph.update(from: Editor(shelf: shelf, handed: handed))

        let after = rows(of: graph)
        #expect(after[0] === before[1] && after[1] === before[0])
    }
}
