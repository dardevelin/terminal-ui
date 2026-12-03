import Foundation
import Testing
@testable import TerminalUI

// SwiftUI's filtered `onKeyPress` forms: a handler for one key, a set of keys
// or a set of characters. Any other key passes the handler by and goes on to
// the views and bindings around it, as does one the handler returns
// `.ignored` for. A filter matches the key as typed, not a chord.

@Suite("onKeyPress filtered by key, keys or characters")
@MainActor
struct KeyPressFilterTests {

    /// A focusable view with `filtered` on it, inside one that records every
    /// key that reaches it.
    private func screen<Filtered: TerminalView>(
        _ log: EventLog,
        _ filtered: @escaping (ModifiedView<Text, FocusableModifier>) -> Filtered
    ) -> KeyScreen<some TerminalView> {
        let screen = KeyScreen {
            VStack { filtered(Text("cell").focusable()) }
                .onKeyPress { event in log.record("outer \(event.key)"); return .handled }
        }
        screen.tab()
        return screen
    }

    @Test func oneKeyRunsItsActionAndPassesTheRestOn() {
        let log = EventLog()
        let screen = screen(log) { $0.onKeyPress(.return) { log.record("return"); return .handled } }
        screen.press(.enter)
        screen.press(.character("x"))
        #expect(log.entries == ["return", "outer character(\"x\")"])
    }

    @Test func aMatchedKeyTheActionIgnoresPassesOn() {
        let log = EventLog()
        let screen = screen(log) { $0.onKeyPress(.escape) { log.record("escape"); return .ignored } }
        screen.press(.escape)
        #expect(log.entries == ["escape", "outer escape"])
    }

    @Test func aCharacterKeyMatchesItsCharacter() {
        let log = EventLog()
        let screen = screen(log) { $0.onKeyPress("q") { log.record("q"); return .handled } }
        screen.press(.character("q"))
        screen.press(.character("w"))
        #expect(log.entries == ["q", "outer character(\"w\")"])
    }

    @Test func aChordIsNotTheKeyItHolds() {
        let log = EventLog()
        let screen = screen(log) {
            $0.onKeyPress(.downArrow) { log.record("down"); return .handled }
                .onKeyPress("c") { log.record("c"); return .handled }
        }
        screen.press(.down, .shift)
        screen.press(.character("c"), .ctrl)
        screen.press(.down)
        #expect(log.entries == ["outer down", "outer character(\"c\")", "down"])
    }

    @Test func aSetOfKeysHandsTheActionTheKeyPressed() {
        let log = EventLog()
        let screen = screen(log) {
            $0.onKeyPress(keys: [.upArrow, .downArrow]) { event in
                log.record("step \(event.key)")
                return .handled
            }
        }
        screen.press(.up)
        screen.press(.down)
        screen.press(.left)
        #expect(log.entries == ["step up", "step down", "outer left"])
    }

    @Test func aSetOfCharactersMatchesEveryCharacterInIt() {
        let log = EventLog()
        let screen = screen(log) {
            $0.onKeyPress(characters: .decimalDigits) { event in
                log.record("digit \(event.key)")
                return .handled
            }
        }
        screen.press(.character("7"))
        screen.press(.character("a"))
        screen.press(.character("1"), .alt)
        screen.press(.enter)
        #expect(log.entries == [
            "digit character(\"7\")",
            "outer character(\"a\")",
            "outer character(\"1\")",
            "outer enter",
        ])
    }

    @Test func shiftIsPartOfACharacter() {
        let log = EventLog()
        let screen = screen(log) {
            $0.onKeyPress(characters: .uppercaseLetters) { _ in log.record("upper"); return .handled }
        }
        screen.press(.character("A"), .shift)
        #expect(log.entries == ["upper"])
    }

    @Test func aKeyEquivalentNamesTheTerminalKey() {
        #expect(KeyEquivalent.return.key == .enter)
        #expect(KeyEquivalent.delete.key == .backspace)
        #expect(KeyEquivalent.deleteForward.key == .delete)
        #expect(KeyEquivalent.space.key == .character(" "))
        let literal: KeyEquivalent = "s"
        #expect(literal.key == .character("s"))
        #expect(KeyEquivalent(.f(5)).key == .f(5))
    }
}
