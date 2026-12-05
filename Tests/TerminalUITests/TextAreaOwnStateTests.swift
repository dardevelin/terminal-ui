import Testing
@testable import TerminalUI

// `TextArea(text:)` is SwiftUI's `TextEditor(text:)`: the app binds the
// document and nothing else, and the editor keeps its caret, selection and
// scroll in its own view state, from one frame to the next and apart from
// every other editor's.

@MainActor
private final class Document {
    var text: String
    init(_ text: String = "") { self.text = text }
    var binding: Binding<String> { Binding(get: { self.text }, set: { self.text = $0 }) }
}

@Suite("A text area with no state binding keeps its own")
@MainActor
struct TextAreaOwnStateTests {

    @Test("Each key lands where the last one left the caret")
    func typingAdvancesTheCaret() {
        let document = Document()
        let screen = KeyScreen { TextArea(text: document.binding) }
        screen.tab()
        screen.type("abc")
        #expect(document.text == "abc")
    }

    @Test("A caret moved by the arrows stays where they put it")
    func caretMovesPersist() {
        let document = Document("one\ntwo")
        let screen = KeyScreen { TextArea(text: document.binding) }
        screen.tab()
        screen.press(.down)
        screen.press(.end)
        screen.type("!")
        #expect(document.text == "one\ntwo!")
    }

    @Test("A selection made with Shift survives to the key that replaces it")
    func selectionPersists() {
        let document = Document("hello")
        let screen = KeyScreen { TextArea(text: document.binding) }
        screen.tab()
        screen.press(.right, .shift)
        screen.press(.right, .shift)
        screen.type("J")
        #expect(document.text == "Jllo")
    }

    @Test("The view scrolled to follow the caret stays scrolled")
    func scrollPersists() {
        let document = Document((0..<30).map { "line \($0)" }.joined(separator: "\n"))
        let screen = KeyScreen(height: 5) { TextArea(text: document.binding, visibleHeight: 5) }
        screen.tab()
        for _ in 0..<10 { screen.press(.down) }
        #expect(screen.rows.last?.hasPrefix("line 10") == true, "\(screen.rows)")
        screen.frame()
        #expect(screen.rows.first?.hasPrefix("line 6") == true, "a frame with no key keeps the view: \(screen.rows)")
        screen.press(.up)
        #expect(screen.rows.first?.hasPrefix("line 6") == true, "the caret is still in view: \(screen.rows)")
    }

    @Test("Two text areas each keep a caret of their own")
    func twoTextAreasDoNotShareState() {
        let first = Document()
        let second = Document()
        let screen = KeyScreen {
            VStack {
                TextArea(text: first.binding, visibleHeight: 2)
                TextArea(text: second.binding, visibleHeight: 2)
            }
        }
        screen.tab()
        screen.type("xx")
        screen.tab()
        screen.type("y")
        screen.tab()
        screen.type("z")
        #expect(first.text == "xxz")
        #expect(second.text == "y")
    }

    @Test("It draws what the bound form draws with a fresh state")
    func drawsAsTheBoundForm() {
        let document = Document("alpha\nbeta")
        let owned = KeyScreen { TextArea(text: document.binding, lineNumbers: true, visibleHeight: 4) }
        let bound = KeyScreen {
            TextArea(text: document.binding, state: .constant(TextAreaState()), lineNumbers: true, visibleHeight: 4)
        }
        #expect(owned.rows == bound.rows)
    }
}
