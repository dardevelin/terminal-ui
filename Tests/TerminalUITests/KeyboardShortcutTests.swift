import Testing
@testable import TerminalUI

// SwiftUI's `keyboardShortcut`: the shortcut presses its control from
// anywhere in the window. Here it is an action bound to its key, matched
// after the focused view and the `.actions` around focus, before the
// framework's defaults; the window is the presentation on top.

@MainActor
private final class Field {
    var text = ""
    var binding: Binding<String> { Binding(get: { self.text }, set: { self.text = $0 }) }
}

@Suite("keyboardShortcut presses its control from anywhere in the window")
@MainActor
struct KeyboardShortcutTests {

    @Test func theShortcutFiresWithFocusElsewhere() {
        let field = Field(), log = EventLog()
        let screen = KeyScreen {
            HStack {
                TextInput(text: field.binding)
                Button("Save") { log.record("save") }.keyboardShortcut("s")
            }
        }
        screen.tab()
        #expect(screen.press(.character("s"), .ctrl))
        #expect(log.entries == ["save"])
        #expect(field.text.isEmpty)
    }

    @Test func theKeyWithoutItsModifiersIsTypedNotPressed() {
        let field = Field(), log = EventLog()
        let screen = KeyScreen {
            HStack {
                TextInput(text: field.binding)
                Button("Save") { log.record("save") }.keyboardShortcut("s")
            }
        }
        screen.tab()
        screen.type("s")
        #expect(field.text == "s")
        #expect(log.entries.isEmpty)
    }

    @Test func aDisabledButtonsShortcutIsSilentAndPassesTheKeyOn() {
        let log = EventLog()
        let screen = KeyScreen {
            VStack {
                Button("Other") { log.record("other") }
                Button("Save") { log.record("save") }.keyboardShortcut("s").disabled(true)
            }
            .actions {
                Action(id: "app.fallback", title: .literal("Fallback")) {
                    MainActor.assumeIsolated { log.record("fallback") }
                }
                .bound(to: .keyboard(.character("s"), .ctrl))
            }
        }
        screen.tab()
        screen.press(.character("s"), .ctrl)
        #expect(log.entries == ["fallback"])
    }

    @Test func aDisabledButtonsShortcutWithNothingElseLeavesTheKeyUntaken() {
        let log = EventLog()
        let screen = KeyScreen {
            VStack {
                Button("Other") { log.record("other") }
                Button("Save") { log.record("save") }.disabled(true).keyboardShortcut("s")
            }
        }
        screen.tab()
        #expect(!screen.press(.character("s"), .ctrl))
        #expect(log.entries.isEmpty)
    }

    @Test func aShortcutBehindAPresentedModalIsSilent() {
        let log = EventLog()
        let screen = KeyScreen {
            VStack {
                Button("Delete") { log.record("delete") }.keyboardShortcut("d")
            }
            .modal(isPresented: true) {
                Button("OK") { log.record("ok") }.keyboardShortcut("o")
            }
        }
        screen.press(.character("d"), .ctrl)
        #expect(log.entries.isEmpty)
        screen.press(.character("o"), .ctrl)
        #expect(log.entries == ["ok"], "a shortcut in the presentation on top answers")
    }

    @Test func aShortcutBehindAModalIsSilentWithFocusLeftBehindIt() {
        let log = EventLog()
        var presented = false
        let screen = KeyScreen {
            VStack {
                Button("Delete") { log.record("delete") }.keyboardShortcut("d")
            }
            .modal(isPresented: presented) { Text("Busy") }
        }
        screen.tab()
        presented = true
        screen.frame()
        screen.press(.character("d"), .ctrl)
        #expect(log.entries.isEmpty)
    }

    @Test func defaultActionTakesReturnFromAFieldWithoutOnSubmit() {
        let field = Field(), log = EventLog()
        let screen = KeyScreen {
            VStack {
                TextInput(text: field.binding)
                Button("OK") { log.record("ok") }.keyboardShortcut(.defaultAction)
            }
        }
        screen.tab()
        screen.press(.enter)
        #expect(log.entries == ["ok"])
    }

    @Test func aFocusedButtonKeepsReturnFromTheDefaultAction() {
        let log = EventLog()
        let screen = KeyScreen {
            HStack {
                Button("Other") { log.record("other") }
                Button("OK") { log.record("ok") }.keyboardShortcut(.defaultAction)
            }
        }
        screen.tab()
        screen.press(.enter)
        #expect(log.entries == ["other"])
    }

    @Test func cancelActionAnswersEscapeBeforeTheFrameworksDismissal() {
        let log = EventLog()
        let screen = KeyScreen {
            HStack {
                Button("Other") { log.record("other") }
                Button("Cancel") { log.record("cancel") }.keyboardShortcut(.cancelAction)
            }
        }
        screen.tab()
        screen.press(.escape)
        #expect(log.entries == ["cancel"])
        #expect(screen.frameworkEscapes == 0)
    }

    @Test func theActionsAroundFocusComeBeforeAShortcutElsewhere() {
        let log = EventLog()
        let screen = KeyScreen {
            HStack {
                Button("Editor") { log.record("editor") }
                    .actions {
                        Action(id: "editor.save", title: .literal("Save buffer")) {
                            MainActor.assumeIsolated { log.record("editor save") }
                        }
                        .bound(to: .keyboard(.character("s"), .ctrl))
                    }
                Button("Save all") { log.record("save all") }.keyboardShortcut("s")
            }
        }
        screen.tab()
        screen.press(.character("s"), .ctrl)
        #expect(log.entries == ["editor save"])
    }

    @Test func twoControlsWithOneShortcutGoToTheFirstInTabOrder() {
        let log = EventLog()
        let screen = KeyScreen {
            VStack {
                Button("First") { log.record("first") }.keyboardShortcut("k")
                Button("Second") { log.record("second") }.keyboardShortcut("k")
            }
        }
        screen.press(.character("k"), .ctrl)
        #expect(log.entries == ["first"])
    }

    @Test func aShortcutOnAToggleFlipsIt() {
        var isOn = false
        let screen = KeyScreen {
            Toggle("Wrap", isOn: Binding(get: { isOn }, set: { isOn = $0 })).keyboardShortcut("w")
        }
        screen.press(.character("w"), .ctrl)
        #expect(isOn)
    }

    @Test func aNilShortcutGivesTheControlNone() {
        let log = EventLog()
        let screen = KeyScreen {
            Button("Save") { log.record("save") }.keyboardShortcut(nil)
        }
        screen.press(.character("s"), .ctrl)
        #expect(log.entries.isEmpty)
    }

    @Test func theShortcutIsAnActionTheReadoutsList() {
        let screen = KeyScreen {
            Button("Save") {}.keyboardShortcut("s")
        }
        let focused = screen.engine.focusedNode(in: screen.graph.root)!
        let actions = ActionDispatch.reachableActions(from: focused)
        #expect(actions.map { $0.title.resolved() }.contains("Save"))
    }
}
