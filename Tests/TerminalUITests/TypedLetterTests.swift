import Testing
@testable import TerminalUI

// Terminal.app and iTerm2 send ß for Option+S, and a German keyboard sends
// ß for ß: the same bytes. The parser reads them as the chord, which a text
// field does not type, so ß, å, ø, ç and £ could not be typed anywhere. A
// chord nothing takes is now the letter it came as.

@Suite("A letter an Option chord also sends can be typed")
@MainActor
struct TypedLetterTests {

    private final class Field { var text = "" }

    /// The key a terminal sending `character` presses.
    private func key(_ character: Character) -> KeyEvent {
        var source = ArrayByteSource(Array(String(character).utf8))
        guard case .key(let event)? = InputParser.parseEvent(from: &source) else {
            fatalError("\(character) is no key")
        }
        return event
    }

    private func screen(over field: Field, onChord: (() -> Void)? = nil) -> KeyScreen<some TerminalView> {
        let text = Binding(get: { field.text }, set: { field.text = $0 })
        let screen = KeyScreen {
            VStack { TextInput(text: text, placeholder: "") }.onKeyPress { event in
                guard let onChord, event.key == .character("s"), event.modifiers == .alt else { return .ignored }
                onChord()
                return .handled
            }
        }
        screen.tab()
        return screen
    }

    @Test func lettersOfOtherKeyboardsAreTyped() {
        let field = Field()
        let screen = screen(over: field)
        for character in "Straße på øl, ça £5 §2 nº" { screen.press(key(character)) }
        #expect(field.text == "Straße på øl, ça £5 §2 nº")
    }

    @Test func aBindingTakesTheChordFirst() {
        let field = Field()
        let presses = PressCount()
        let screen = screen(over: field, onChord: { presses.increment() })
        screen.press(key("ß"))
        #expect(presses.count == 1)
        #expect(field.text == "")
    }

    /// Option+B, which moves back a word, types no ∫.
    @Test func anEditingChordStillEdits() {
        let field = Field()
        let screen = screen(over: field)
        for character in "one two" { screen.press(key(character)) }
        screen.press(key("∫"))
        screen.press(key("x"))
        #expect(field.text == "one xtwo")
    }

    /// Sent as ESC s, Option+S is a chord and came as no letter.
    @Test func aChordSentAsOneTypesNothing() {
        let field = Field()
        let screen = screen(over: field)
        screen.press(KeyEvent(key: .character("s"), modifiers: .alt))
        #expect(field.text == "")
    }
}

@Suite("A counter below zero and a text of CRLF lines")
@MainActor
struct CounterAndLineWidthTests {

    @Test func aSpinnerAndATickerCountBelowZero() {
        #expect(Spinner(frame: -1).text == SpinnerStyle.dots.frames.last)
        let offset = Binding<Int>.constant(-3)
        let screen = KeyScreen {
            VStack { Spinner(frame: -1); MorseTicker("SOS", scrollOffset: offset, width: 10) }
        }
        #expect(screen.rows[0] == SpinnerStyle.dots.frames.last)
    }

    @Test func aCurveOfNoStepsDrawsNothing() {
        var canvas = BrailleCanvas(width: 4, height: 2)
        let blank = canvas.render()
        canvas.quadraticBezier(x0: 0, y0: 0, cx: 2, cy: 2, x1: 4, y1: 0, steps: 0)
        canvas.cubicBezier(x0: 0, y0: 0, cx0: 1, cy0: 1, cx1: 2, cy1: 2, x1: 4, y1: 0, steps: 0)
        #expect(canvas.render() == blank)
    }

    @Test func aTextIsAsWideAsItsWidestLineHoweverLinesEnd() {
        #expect(GraphMeasurer.maxLineWidth("one\r\nthree\r\ntwo") == 5)
    }
}
