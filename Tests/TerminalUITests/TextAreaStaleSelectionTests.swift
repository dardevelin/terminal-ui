import Testing
@testable import TerminalUI

// The document lives in the app's binding and the caret and selection in the
// editor's state, so an app that loads a shorter file, or clears the text,
// leaves a selection over lines that are gone. The caret was brought back
// into the text and the selection was not: the next key that replaced it
// indexed past the last line.

@Suite("TextArea — a selection its text has outrun")
@MainActor
struct TextAreaStaleSelectionTests {

    /// An editor whose app replaced `text` after `selection` was made.
    private final class Editor {
        var text: String
        var state = TextAreaState()

        init(_ text: String, selection: TextAreaSelection) {
            self.text = text
            state.selection = selection
            state.cursor = selection.end
        }

        var textBinding: Binding<String> { Binding(get: { self.text }, set: { self.text = $0 }) }
        var stateBinding: Binding<TextAreaState> { Binding(get: { self.state }, set: { self.state = $0 }) }

        func press(_ key: Key, _ modifiers: KeyModifiers = []) {
            _ = TextArea.handleKey(KeyEvent(key: key, modifiers: modifiers), text: textBinding,
                                   state: stateBinding, visibleHeight: 5)
        }

        func paste(_ payload: String) {
            TextArea.handlePaste(payload, text: textBinding, state: stateBinding, visibleHeight: 5)
        }
    }

    private nonisolated static let threeRows = TextAreaSelection(start: .zero, end: TextAreaCursor(row: 2, col: 1))
    private nonisolated static let threeRowsBackwards = TextAreaSelection(start: TextAreaCursor(row: 2, col: 1), end: .zero)

    @Test("Typing over a selection of cleared text types", arguments: [threeRows, threeRowsBackwards])
    func typing(selection: TextAreaSelection) {
        let editor = Editor("", selection: selection)
        editor.press(.character("x"))
        #expect(editor.text == "x")
        #expect(editor.state.cursor == TextAreaCursor(row: 0, col: 1))
        #expect(editor.state.selection == nil)
    }

    @Test("Pasting over a selection of cleared text pastes")
    func pasting() {
        let editor = Editor("", selection: Self.threeRows)
        editor.paste("p\nq")
        #expect(editor.text == "p\nq")
        #expect(editor.state.cursor == TextAreaCursor(row: 1, col: 1))
    }

    @Test("A deletion takes the part of the selection still in the text")
    func deletingWhatIsLeft() {
        let editor = Editor("abc\nx", selection: TextAreaSelection(
            start: TextAreaCursor(row: 0, col: 2), end: TextAreaCursor(row: 4, col: 3)))
        editor.press(.backspace)
        #expect(editor.text == "ab")
        #expect(editor.state.cursor == TextAreaCursor(row: 0, col: 2))
    }

    @Test("A selection wholly past the text selects nothing, so Backspace takes one character")
    func nothingLeft() {
        let editor = Editor("hello", selection: TextAreaSelection(
            start: TextAreaCursor(row: 3, col: 0), end: TextAreaCursor(row: 4, col: 2)))
        editor.press(.backspace)
        #expect(editor.text == "hell")
    }

    @Test("Shift and an arrow extend the selection from an anchor in the text")
    func extending() {
        let editor = Editor("ab", selection: Self.threeRowsBackwards)
        editor.press(.right, .shift)
        #expect(editor.state.selection == TextAreaSelection(start: TextAreaCursor(row: 0, col: 2),
                                                            end: TextAreaCursor(row: 0, col: 1)))
    }

    @Test("Undo and redo step through edits made over a stale selection")
    func undoing() {
        let editor = Editor("", selection: Self.threeRows)
        editor.press(.character("x"))
        editor.press(.character("z"), .ctrl)
        #expect(editor.text == "")
        #expect(editor.state.cursor == .zero)
        #expect(editor.state.selection == TextAreaSelection(start: .zero, end: .zero))
        editor.press(.character("z"), [.ctrl, .shift])
        #expect(editor.text == "x")
    }
}
