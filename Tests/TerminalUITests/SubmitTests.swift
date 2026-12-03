import Testing
@testable import TerminalUI

// SwiftUI's `onSubmit`: Return in a text field runs the submit actions around
// it, from the field up, and goes no further. A field with none around it
// leaves Return alone, as `TextInput` always did, so apps that took it in an
// `onKeyPress` above keep working.

@MainActor
private final class Fields {
    var first = ""
    var second = ""
    var firstBinding: Binding<String> { Binding(get: { self.first }, set: { self.first = $0 }) }
    var secondBinding: Binding<String> { Binding(get: { self.second }, set: { self.second = $0 }) }
}

@Suite("onSubmit runs when Return submits a text field")
@MainActor
struct SubmitTests {

    @Test func returnInAFocusedFieldSubmitsIt() {
        let fields = Fields(), log = EventLog()
        let screen = KeyScreen {
            TextInput(text: fields.firstBinding).onSubmit { log.record("submit \(fields.first)") }
        }
        screen.tab()
        screen.type("ada")
        #expect(screen.press(.enter), "submitting takes the key")
        #expect(log.entries == ["submit ada"])
        #expect(fields.first == "ada", "Return types nothing")
    }

    @Test func otherKeysDoNotSubmit() {
        let fields = Fields(), log = EventLog()
        let screen = KeyScreen {
            TextInput(text: fields.firstBinding).onSubmit { log.record("submit") }
        }
        screen.tab()
        screen.type("x")
        screen.press(.left)
        screen.press(.escape)
        screen.press(.activate)
        screen.press(.enter, .shift)
        screen.press(.enter, .ctrl)
        #expect(log.entries.isEmpty)
    }

    @Test func aFieldWithoutOnSubmitLeavesReturnToTheViewsAboveIt() {
        let fields = Fields(), log = EventLog()
        let screen = KeyScreen {
            VStack { TextInput(text: fields.firstBinding) }
                .onKeyPress(.return) { log.record("outer return"); return .handled }
        }
        screen.tab()
        screen.press(.enter)
        #expect(log.entries == ["outer return"])
    }

    @Test func submittingKeepsReturnFromTheViewsAboveIt() {
        let fields = Fields(), log = EventLog()
        let screen = KeyScreen {
            VStack {
                TextInput(text: fields.firstBinding).onSubmit { log.record("submit") }
                Button("OK") { log.record("ok") }.keyboardShortcut(.defaultAction)
            }
            .onKeyPress(.return) { log.record("outer return"); return .handled }
        }
        screen.tab()
        screen.press(.enter)
        #expect(log.entries == ["submit"])
    }

    @Test func onSubmitOnAContainerServesEveryFieldInIt() {
        let fields = Fields(), log = EventLog()
        let screen = KeyScreen {
            VStack {
                TextInput(text: fields.firstBinding)
                TextInput(text: fields.secondBinding)
            }
            .onSubmit { log.record("form") }
        }
        screen.tab()
        screen.press(.enter)
        screen.tab()
        screen.press(.enter)
        #expect(log.entries == ["form", "form"])
    }

    @Test func everyOnSubmitAroundTheFieldRunsInnermostFirst() {
        let fields = Fields(), log = EventLog()
        let screen = KeyScreen {
            VStack {
                TextInput(text: fields.firstBinding).onSubmit { log.record("field") }
            }
            .onSubmit { log.record("form") }
        }
        screen.tab()
        screen.press(.enter)
        #expect(log.entries == ["field", "form"])
    }

    @Test func submitScopeKeepsAFieldsSubmissionFromTheActionsAbove() {
        let fields = Fields(), log = EventLog()
        let screen = KeyScreen {
            VStack {
                TextInput(text: fields.firstBinding)
                TextInput(text: fields.secondBinding)
                    .onSubmit { log.record("tags") }
                    .submitScope()
            }
            .onSubmit { log.record("form") }
        }
        screen.tab(2)
        screen.press(.enter)
        #expect(log.entries == ["tags"])
        screen.tab()
        screen.press(.enter)
        #expect(log.entries == ["tags", "form"])
    }

    @Test func aButtonInsideAnOnSubmitIsPressedNotSubmitted() {
        let log = EventLog()
        let screen = KeyScreen {
            VStack { Button("Go") { log.record("go") } }
                .onSubmit { log.record("submit") }
        }
        screen.tab()
        screen.press(.enter)
        #expect(log.entries == ["go"])
    }

    @Test func theSubmitActionIsTheOneInPlaceWhenReturnIsPressed() {
        let fields = Fields(), log = EventLog()
        var label = "before"
        let screen = KeyScreen {
            TextInput(text: fields.firstBinding).onSubmit { [label] in log.record(label) }
        }
        screen.tab()
        label = "after"
        screen.frame()
        screen.press(.enter)
        #expect(log.entries == ["after"])
    }
}
