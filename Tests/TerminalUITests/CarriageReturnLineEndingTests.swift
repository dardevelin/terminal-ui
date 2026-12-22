import Testing
@testable import TerminalUI

// "\r\n" is one Character (UAX #29 GB3) and is not equal to "\n", so text
// split on "\n" kept a CRLF document as one line while the renderer, which
// knows both, drew it as several: the caret, the gutter and a diff all
// counted lines that were not the ones on screen.

@Suite("CRLF line endings")
@MainActor
struct CarriageReturnLineEndingTests {

    // MARK: - TextArea

    private final class Editor {
        var text: String
        var state = TextAreaState()

        /// `marked`'s text, the caret at its `|`.
        init(_ marked: String) {
            let (text, cursor) = MarkedText.split(marked)
            self.text = text
            let position = TextLines.position(of: cursor, in: TextLines.split(text))
            state.cursor = TextAreaCursor(row: position.row, col: position.col)
        }

        var textBinding: Binding<String> { Binding(get: { self.text }, set: { self.text = $0 }) }
        var stateBinding: Binding<TextAreaState> { Binding(get: { self.state }, set: { self.state = $0 }) }
        var marked: String {
            MarkedText.mark(text, cursor: TextLines.offset(row: state.cursor.row, col: state.cursor.col,
                                                           in: TextLines.split(text)))
        }

        func press(_ key: Key, _ modifiers: KeyModifiers = [], killBuffer: KillBuffer = KillBuffer()) {
            var environment = EnvironmentValues()
            environment.killBuffer = killBuffer
            _ = TextArea.handleKey(KeyEvent(key: key, modifiers: modifiers), text: textBinding,
                                   state: stateBinding, visibleHeight: 5, textEditing: environment.textEditing)
        }
    }

    @Test("An editor numbers and draws a CRLF document's lines")
    func editorRows() {
        let editor = Editor("|a\r\nb\r\n")
        let view = TextArea(text: editor.textBinding, state: editor.stateBinding, lineNumbers: true)
        #expect(renderedBuffer(view, width: 12, height: 4).rowTexts == ["  1 │ a", "  2 │ b", "  3 │", "  ~ │"])
    }

    @Test("The caret moves by a CRLF document's lines")
    func caret() {
        let editor = Editor("ab|c\r\ndef")
        editor.press(.down)
        #expect(editor.marked == "abc\r\nde|f")
        editor.press(.home)
        #expect(editor.marked == "abc\r\n|def")
        editor.press(.left)
        #expect(editor.marked == "abc|\r\ndef")
        editor.press(.home)
        editor.press(.end)
        #expect(editor.marked == "abc|\r\ndef")
    }

    @Test("An edit leaves the line endings it does not touch")
    func untouchedEndings() {
        let editor = Editor("a\r\nb|\nc\r\nd")
        editor.press(.character("x"))
        #expect(editor.text == "a\r\nbx\nc\r\nd")
        editor.press(.backspace)
        #expect(editor.text == "a\r\nb\nc\r\nd")
        editor.press(.delete)
        #expect(editor.text == "a\r\nbc\r\nd")
        editor.state.selection = TextAreaSelection(start: .zero, end: TextAreaCursor(row: 1, col: 1))
        editor.press(.character("y"))
        #expect(editor.text == "yc\r\nd")
        editor.press(.character("z"), .ctrl)
        #expect(editor.text == "a\r\nbc\r\nd")
    }

    @Test("A line break put in takes the document's ending", arguments: [
        ("a\r\nb|", "a\r\nb\r\n|"), ("a\nb|", "a\nb\n|"), ("a|", "a\n|"), ("a\r\nb\nc|", "a\r\nb\nc\r\n|"),
    ])
    func insertedBreaks(before: String, after: String) {
        let typed = Editor(before)
        typed.press(.enter)
        #expect(typed.marked == after)

        let pasted = Editor(before)
        TextArea.handlePaste("\n", text: pasted.textBinding, state: pasted.stateBinding, visibleHeight: 5)
        #expect(pasted.marked == after)
    }

    @Test("Text killed in one document yanks with the other's endings")
    func yanking() {
        let killBuffer = KillBuffer()
        let unix = Editor("one|\ntwo")
        unix.press(.character("k"), .ctrl, killBuffer: killBuffer)
        #expect(unix.text == "onetwo")
        let windows = Editor("a\r\nb|")
        windows.press(.character("y"), .ctrl, killBuffer: killBuffer)
        #expect(windows.marked == "a\r\nb\r\n|")
    }

    // MARK: - PromptInput

    @Test("A prompt pastes into a CRLF draft with its endings, marker and all")
    func prompt() {
        var text = "a\r\nb"
        var state = PromptInputState()
        (state.cursorRow, state.cursorCol) = (1, 1)
        let textBinding = Binding(get: { text }, set: { text = $0 })
        let stateBinding = Binding(get: { state }, set: { state = $0 })
        PromptInput.handlePaste("l1\nl2", text: textBinding, state: stateBinding, maxVisibleLines: 8, wrapWidth: 40)
        #expect(text == "a\r\nbl1\r\nl2")
        let rows = renderedBuffer(PromptInput(text: textBinding, state: stateBinding), width: 42, height: 2).rowTexts
        #expect(rows == ["❯ a", "  b[Pasted text #1 +2 lines]"])
    }

    // MARK: - CodeView and DiffView

    @Test("A code view numbers CRLF code's lines")
    func codeView() {
        let view = CodeView("a\r\nb\r\n", lineNumbers: true)
        #expect(renderedBuffer(view, width: 10, height: 3).rowTexts == ["1  a", "2  b", ""])
    }

    @Test("A diff compares lines whatever ends them")
    func diff() {
        let changed = DiffEngine.diff(original: "a\r\nb\r\nc", modified: "a\r\nx\r\nc")
        #expect(changed.map(\.kind) == [.unchanged, .removed, .added, .unchanged])
        #expect(changed.map(\.text) == ["a", "b", "x", "c"])
        #expect(DiffEngine.diff(original: "a\r\nb", modified: "a\nb").map(\.kind) == [.unchanged, .unchanged])
    }
}
