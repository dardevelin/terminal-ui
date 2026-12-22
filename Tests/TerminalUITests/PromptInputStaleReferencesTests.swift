import Foundation
import Testing
@testable import TerminalUI

// A paste marker is a range over the prompt's text, and the text is the
// app's to set. A marker kept over text the app had since cleared indexed
// past its end; one kept over text the app had replaced hid the new text
// behind the old paste's label.

@Suite("PromptInput — markers its text no longer holds")
@MainActor
struct PromptInputStaleReferencesTests {

    private final class Prompt {
        var text = ""
        var state = PromptInputState()
        var submitted: [String] = []

        var textBinding: Binding<String> { Binding(get: { self.text }, set: { self.text = $0 }) }
        var stateBinding: Binding<PromptInputState> { Binding(get: { self.state }, set: { self.state = $0 }) }

        func press(_ key: Key, _ modifiers: KeyModifiers = []) {
            _ = PromptInput.handleKey(KeyEvent(key: key, modifiers: modifiers), text: textBinding,
                                      state: stateBinding, onSubmit: { self.submitted.append($0) },
                                      promptWidth: 2, maxVisibleLines: 8, wrapWidth: 40)
        }

        func type(_ text: String) {
            for character in text { press(.character(character)) }
        }

        func paste(_ payload: String) {
            PromptInput.handlePaste(payload, text: textBinding, state: stateBinding,
                                    maxVisibleLines: 8, wrapWidth: 40)
        }

        /// The rows drawn, blank ones left out.
        @MainActor var rows: [String] {
            renderedBuffer(PromptInput(text: textBinding, state: stateBinding), width: 42, height: 6)
                .rowTexts.filter { !$0.isEmpty }
        }
    }

    @Test("Text the app cleared draws an empty prompt")
    func clearedText() {
        let prompt = Prompt()
        prompt.type("see ")
        prompt.paste("l1\nl2\nl3")
        prompt.text = ""
        #expect(prompt.rows == ["❯"])
        prompt.type("x")
        #expect(prompt.text == "x")
        #expect(prompt.state.references.isEmpty)
        #expect(prompt.rows == ["❯ x"])
    }

    @Test("Text cleared under a marker that began it draws no marker")
    func clearedUnderAMarkerAtTheStart() {
        let prompt = Prompt()
        prompt.paste("l1\nl2\nl3")
        prompt.text = ""
        #expect(prompt.rows == ["❯"])
        prompt.paste("l1\nl2\nl3")
        #expect(prompt.text == "l1\nl2\nl3", "pasted afresh, not expanded in place")
        #expect(prompt.state.references.count == 1)
    }

    @Test("Text the app replaced is shown, not hidden behind the old marker")
    func replacedText() {
        let prompt = Prompt()
        prompt.paste("l1\nl2\nl3")
        prompt.text = "something else entirely"
        #expect(prompt.rows == ["❯ something else entirely"])
    }

    @Test("A marker whose text is still in place is kept when the app adds to the end")
    func appendedText() {
        let prompt = Prompt()
        prompt.paste("l1\nl2\nl3")
        prompt.text += " and more"
        #expect(prompt.rows.first == "❯ [Pasted text #1 +3 lines] and more")
        prompt.type("!")
        #expect(prompt.state.references.count == 1)
    }

    @Test("A recalled prompt's marker is where its trimmed text has it")
    func leadingWhitespace() {
        let prompt = Prompt()
        prompt.type("  ")
        prompt.paste("l1\nl2\nl3")
        prompt.type(" ok")
        prompt.press(.enter)
        #expect(prompt.submitted == ["l1\nl2\nl3 ok"])
        prompt.press(.up)
        #expect(prompt.text == "l1\nl2\nl3 ok")
        #expect(prompt.rows == ["❯ [Pasted text #1 +3 lines] ok"])
    }

    @Test("A paste whose last newline was trimmed is recalled whole", arguments: [false, true])
    func trailingNewline(expanded: Bool) {
        let prompt = Prompt()
        prompt.paste("line1\nline2\n")
        if expanded { prompt.paste("line1\nline2\n") }
        prompt.press(.enter)
        prompt.press(.up)
        #expect(prompt.text == "line1\nline2")
        #expect(prompt.state.references.map(\.length) == ["line1\nline2".count])
        #expect(prompt.rows == (expanded ? ["❯ line1", "  line2"]
                                         : ["❯ [Pasted text #1 +3 lines]", "paste again to expand"]))
        if !expanded {
            prompt.press(.backspace)
            #expect(prompt.text == "", "the marker is still deleted whole")
        }
    }

    @Test("A paste of nothing but trimmed whitespace leaves no marker in history")
    func trimmedAway() {
        let prompt = Prompt()
        prompt.type("a")
        prompt.paste("\n\n")
        prompt.press(.enter)
        #expect(prompt.state.history.map(\.text) == ["a"])
        #expect(prompt.state.history.first?.references.isEmpty == true)
    }

    @Test("An image after trimmed whitespace stays at the end of the text")
    func trimmedBeforeAnImage() {
        let prompt = Prompt()
        prompt.type("foo ")
        prompt.state.buffers = [PasteBuffer(id: 1, content: .image(bytes: Data(), mimeType: "image/png"))]
        prompt.state.references = [PasteReference(id: 1, bufferID: 1, start: 4, length: 0)]
        prompt.press(.enter)
        prompt.press(.up)
        #expect(prompt.rows.first == "❯ foo[Image #1]")
    }

    @Test("History an app restored with markers that do not fit recalls its text")
    func restoredHistory() {
        let prompt = Prompt()
        prompt.state.history = [PromptInputHistoryEntry(text: "short", references: [
            PasteReference(id: 1, bufferID: 1, start: 2, length: 90),
            PasteReference(id: 2, bufferID: 1, start: -3, length: 2),
            PasteReference(id: 3, bufferID: 1, start: 1, length: -1),
        ])]
        prompt.press(.up)
        #expect(prompt.rows == ["❯ short"])
        #expect(prompt.state.references.isEmpty)
    }

    @Test("Of two markers over the same text, one is drawn")
    func overlapping() {
        let prompt = Prompt()
        prompt.text = "abcdef"
        prompt.state.references = [PasteReference(id: 1, bufferID: 1, start: 0, length: 4),
                                   PasteReference(id: 2, bufferID: 1, start: 2, length: 4)]
        #expect(prompt.rows == ["❯ [Pasted text #1 +0 chars]ef"])
    }
}
