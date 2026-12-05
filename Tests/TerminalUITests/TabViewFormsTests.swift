import Observation
import Testing
@testable import TerminalUI

// `TabView` selected an `Int` index and its builder took tabs written out one
// by one. SwiftUI's forms are here too: a selection of any `Hashable` value,
// each tab chosen by its `value:` or `.tag(_:)` — or, in a `ForEach`, by its
// element's id — and tabs that `if`, `else` and `ForEach` put in and take out.

private enum Mailbox: Hashable {
    case inbox, sent, drafts, archive
}

private struct Folder: Identifiable {
    let id: Int
    let name: String
}

@Observable
private final class Selected<Value> {
    var value: Value
    init(_ value: Value) { self.value = value }
    var binding: Binding<Value> { Binding(get: { self.value }, set: { self.value = $0 }) }
}

@Observable
private final class Shown {
    var flag: Bool
    var folders: [Folder]
    init(_ flag: Bool = true, folders: [Folder] = []) {
        self.flag = flag
        self.folders = folders
    }
}

/// A view drawn frame by frame as the runtime draws it, its tab bar focused
/// at launch, with keys and clicks routed as the runtime routes them.
@MainActor
private final class Screen<Content: TerminalView> {
    let engine = FocusEngine()
    let graph = AttributeGraph()
    let width: Int
    let height: Int
    let view: () -> Content

    init(width: Int = 60, height: Int = 6, _ view: @escaping () -> Content) {
        self.width = width
        self.height = height
        self.view = view
    }

    var root: AttributeNode { graph.root! }

    @discardableResult
    func frame() -> [String] {
        var environment = EnvironmentValues()
        environment.terminalSize = TerminalSize(cols: width, rows: height)
        var buffer = CellBuffer(width: width, height: height)
        let rect = Rect(x: 0, y: 0, width: width, height: height)
        GraphContext.$currentFocusEngine.withValue(engine) {
            GraphContext.$currentEnvironment.withValue(environment) {
                GraphContext.$currentProposedSize.withValue(Size(width: width, height: height)) {
                    graph.update(from: view())
                    Layout.measureAndPlace(graph: root, in: rect)
                    GraphRenderer.render(root, into: &buffer, context: RenderContext(rect: rect))
                }
            }
        }
        engine.rebuildIndex(root: root)
        if engine.keyboardFocusID == nil { engine.focusNext() }
        return buffer.rowTexts
    }

    /// The pane under the bar and its divider.
    var pane: String { frame()[2].trimmingCharacters(in: .whitespaces) }

    /// Presses a key, the graph settled first, as the runtime settles it
    /// before each key.
    func press(_ key: Key, _ modifiers: KeyModifiers = []) {
        frame()
        _ = engine.routeKeyEvent(KeyEvent(key: key, modifiers: modifiers), root: root)
    }

    /// Clicks the tab whose label is `label`, where the bar draws it.
    func click(_ label: String) {
        let bar = frame()[0]
        guard let range = bar.range(of: label) else {
            Issue.record("no tab \(label) in the bar: \(bar)")
            return
        }
        let column = bar.distance(from: bar.startIndex, to: range.lowerBound)
        engine.handlePress(PointerPress(x: column, y: 0), root: root)
    }
}

/// A pane with state of its own, to see whether it is kept.
private struct Counter: TerminalView {
    let name: String
    let counts: Counts
    @TerminalState var count = 0
    var body: some TerminalView {
        counts.bindings[name] = $count
        return Text("\(name) \(count)")
    }
}

private final class Counts {
    var bindings: [String: Binding<Int>] = [:]
}

@Suite("TabView takes SwiftUI's forms: a selection by value, tabs that come and go")
@MainActor
struct TabViewFormsTests {

    // MARK: Selection by value

    @Test func theSelectionNamesATabByItsTag() {
        let selection = Selected(Mailbox.sent)
        let screen = Screen {
            TabView(selection: selection.binding) {
                Tab("Inbox") { Text("inbox pane") }.tag(Mailbox.inbox)
                Tab("Sent") { Text("sent pane") }.tag(Mailbox.sent)
                Tab("Drafts") { Text("drafts pane") }.tag(Mailbox.drafts)
            }
        }
        #expect(screen.pane == "sent pane")
        screen.press(.right)
        #expect(selection.value == .drafts)
        #expect(screen.pane == "drafts pane")
        screen.press(.home)
        #expect(selection.value == .inbox)
        screen.click("Sent")
        #expect(selection.value == .sent)
        #expect(screen.pane == "sent pane")
        selection.value = .drafts
        #expect(screen.pane == "drafts pane", "the app moves the selection too")
    }

    @Test func aTabMadeWithAValueIsSelectedByIt() {
        let selection = Selected("home")
        let shown = Shown(folders: [Folder(id: 1, name: "Work"), Folder(id: 2, name: "Home")])
        let screen = Screen {
            TabView(selection: selection.binding) {
                Tab("Inbox", value: "inbox") { Text("inbox pane") }
                ForEach(shown.folders) { folder in
                    Tab(folder.name, value: folder.name.lowercased()) { Text("\(folder.name) pane") }
                }
            }
        }
        #expect(screen.pane == "Home pane", "a value replaces a ForEach element's id")
        screen.press(.home)
        #expect(selection.value == "inbox")
        screen.click("Work")
        #expect(selection.value == "work")
    }

    @Test func intTagsAreValuesNotPositions() {
        let selection = Selected(20)
        let screen = Screen {
            TabView(selection: selection.binding) {
                Tab("Ten") { Text("ten pane") }.tag(10)
                Tab("Twenty") { Text("twenty pane") }.tag(20)
                Tab("Thirty") { Text("thirty pane") }.tag(30)
            }
        }
        #expect(screen.pane == "twenty pane")
        screen.press(.right)
        #expect(selection.value == 30)
        screen.press(.character("1"))
        #expect(selection.value == 10)
    }

    @Test func untaggedTabsUnderAnIntSelectionAreStillIndexed() {
        let selection = Selected(7)
        let screen = Screen {
            TabView(selection: selection.binding) {
                Tab("One") { Text("one pane") }
                Tab("Two") { Text("two pane") }
            }
        }
        #expect(screen.pane == "two pane", "an index past the end shows the last tab, as before")
        screen.press(.home)
        #expect(selection.value == 0)
    }

    @Test func anOptionalSelectionMatchesTagsOfItsWrappedType() {
        let selection = Selected<Mailbox?>(.sent)
        let screen = Screen {
            TabView(selection: selection.binding) {
                Tab("Inbox") { Text("inbox pane") }.tag(Mailbox.inbox)
                Tab("Sent") { Text("sent pane") }.tag(Mailbox.sent)
            }
        }
        #expect(screen.pane == "sent pane")
        screen.press(.left)
        #expect(selection.value == .inbox)
    }

    // MARK: Tags that match nothing

    @Test func aSelectionMatchingNoTagShowsTheFirstTabAndLeavesTheBindingAlone() {
        let selection = Selected(Mailbox.archive)
        let screen = Screen {
            TabView(selection: selection.binding) {
                Tab("Inbox") { Text("inbox pane") }.tag(Mailbox.inbox)
                Tab("Sent") { Text("sent pane") }.tag(Mailbox.sent)
            }
        }
        #expect(screen.pane == "inbox pane")
        #expect(selection.value == .archive)
        screen.press(.right)
        #expect(selection.value == .sent, "the arrows move on from the tab shown")
    }

    @Test func anUntaggedTabIsDrawnButPassedOver() {
        let selection = Selected(Mailbox.inbox)
        let screen = Screen {
            TabView(selection: selection.binding) {
                Tab("Inbox") { Text("inbox pane") }.tag(Mailbox.inbox)
                Tab("Help") { Text("help pane") }
                Tab("Sent") { Text("sent pane") }.tag(Mailbox.sent)
                Tab("Other") { Text("other pane") }.tag("other")
            }
        }
        #expect(screen.frame()[0].contains("Help"))
        screen.press(.right)
        #expect(selection.value == .sent, "the untagged tab is passed over")
        screen.press(.right)
        #expect(selection.value == .sent, "a tag of another type is passed over too")
        screen.click("Help")
        #expect(selection.value == .sent)
        #expect(screen.pane == "sent pane")
        screen.press(.character("2"))
        #expect(selection.value == .sent)
        screen.press(.end)
        #expect(selection.value == .sent)
        screen.press(.home)
        #expect(selection.value == .inbox)
    }

    // MARK: Tabs that come and go

    @Test func anIfPutsATabInAndTakesItOut() {
        let selection = Selected(Mailbox.inbox)
        let shown = Shown(false)
        let screen = Screen {
            TabView(selection: selection.binding) {
                Tab("Inbox") { Text("inbox pane") }.tag(Mailbox.inbox)
                if shown.flag {
                    Tab("Drafts") { Text("drafts pane") }.tag(Mailbox.drafts)
                }
                Tab("Sent") { Text("sent pane") }.tag(Mailbox.sent)
            }
        }
        #expect(!screen.frame()[0].contains("Drafts"))
        shown.flag = true
        #expect(screen.frame()[0].contains("Drafts"))
        screen.press(.right)
        #expect(selection.value == .drafts)
        #expect(screen.pane == "drafts pane")
    }

    @Test func ifAndElseEachGiveTheirOwnTab() {
        let selection = Selected(Mailbox.drafts)
        let shown = Shown(true)
        let screen = Screen {
            TabView(selection: selection.binding) {
                if shown.flag {
                    Tab("Drafts") { Text("drafts pane") }.tag(Mailbox.drafts)
                } else {
                    Tab("Archive") { Text("archive pane") }.tag(Mailbox.archive)
                }
            }
        }
        #expect(screen.pane == "drafts pane")
        shown.flag = false
        #expect(screen.pane == "archive pane")
        #expect(selection.value == .drafts, "the tab shown in its place is not chosen for the reader")
    }

    @Test func forEachTabsAreTaggedWithTheirIDs() {
        let selection = Selected(2)
        let shown = Shown(folders: [Folder(id: 1, name: "Work"), Folder(id: 2, name: "Home")])
        let screen = Screen {
            TabView(selection: selection.binding) {
                ForEach(shown.folders) { folder in
                    Tab(folder.name) { Text("\(folder.name) pane") }
                }
            }
        }
        #expect(screen.pane == "Home pane")
        screen.click("Work")
        #expect(selection.value == 1)
    }

    @Test func aTagOnForEachTabsReplacesTheirIDs() {
        let selection = Selected("home")
        let shown = Shown(folders: [Folder(id: 1, name: "Work"), Folder(id: 2, name: "Home")])
        let screen = Screen {
            TabView(selection: selection.binding) {
                Tab("All") { Text("all pane") }.tag("all")
                ForEach(shown.folders) { folder in
                    Tab(folder.name) { Text("\(folder.name) pane") }.tag(folder.name.lowercased())
                }
            }
        }
        #expect(screen.pane == "Home pane")
        screen.press(.left)
        #expect(selection.value == "work")
        screen.press(.left)
        #expect(selection.value == "all")
    }

    @Test func theSelectionStaysOnItsTagWhenAnEarlierTabLeaves() {
        let selection = Selected(Mailbox.sent)
        let shown = Shown(true)
        let screen = Screen {
            TabView(selection: selection.binding) {
                if shown.flag {
                    Tab("Inbox") { Text("inbox pane") }.tag(Mailbox.inbox)
                }
                Tab("Drafts") { Text("drafts pane") }.tag(Mailbox.drafts)
                Tab("Sent") { Text("sent pane") }.tag(Mailbox.sent)
            }
        }
        #expect(screen.pane == "sent pane")
        shown.flag = false
        #expect(screen.pane == "sent pane")
        #expect(selection.value == .sent)
    }

    // MARK: A selection the tab view owns

    @Test func anOwnedSelectionStartsAtTheFirstTabAndStaysOnItsTab() {
        let shown = Shown(true)
        let screen = Screen {
            TabView {
                if shown.flag {
                    Tab("Inbox") { Text("inbox pane") }
                }
                Tab("Drafts") { Text("drafts pane") }
                Tab("Sent") { Text("sent pane") }
            }
        }
        #expect(screen.pane == "inbox pane")
        screen.press(.end)
        #expect(screen.pane == "sent pane")
        shown.flag = false
        #expect(screen.pane == "sent pane", "the tab chosen stays chosen as an earlier one leaves")
        screen.press(.left)
        #expect(screen.pane == "drafts pane")
    }

    @Test func anOwnedSelectionCanChooseUntaggedTabs() {
        let screen = Screen {
            TabView {
                Tab("Inbox") { Text("inbox pane") }.tag(Mailbox.inbox)
                Tab("Help") { Text("help pane") }
            }
        }
        screen.press(.right)
        #expect(screen.pane == "help pane")
    }

    // MARK: Identity

    @Test func tabsOfOneTypeDoNotShareState() {
        let counts = Counts()
        let screen = Screen {
            TabView {
                Tab("A") { Counter(name: "a", counts: counts) }
                Tab("B") { Counter(name: "b", counts: counts) }
            }
        }
        screen.frame()
        counts.bindings["a"]?.wrappedValue = 3
        #expect(screen.pane == "a 3")
        screen.press(.right)
        #expect(screen.pane == "b 0", "the second tab's counter is its own, not the first's")
    }

    @Test func theSelectedTabKeepsItsStateAsTabsComeAndGo() {
        let counts = Counts()
        let shown = Shown(true)
        let selection = Selected(Mailbox.sent)
        let screen = Screen {
            TabView(selection: selection.binding) {
                if shown.flag {
                    Tab("Inbox") { Counter(name: "inbox", counts: counts) }.tag(Mailbox.inbox)
                }
                Tab("Sent") { Counter(name: "sent", counts: counts) }.tag(Mailbox.sent)
            }
        }
        screen.frame()
        counts.bindings["sent"]?.wrappedValue = 5
        #expect(screen.pane == "sent 5")
        shown.flag = false
        #expect(screen.pane == "sent 5")
        shown.flag = true
        #expect(screen.pane == "sent 5")
    }
}
