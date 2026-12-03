import Testing
@testable import TerminalUI

private struct ButtonTestTheme: Theme {
    var error: Color = .magenta
    var foregroundMuted: Color = .cyan
}

@Suite("Button labels and roles")
@MainActor
struct ButtonTests {
    @Test func stringLabelIsUnchanged() {
        let button = Button("Save") {}
        #expect(button.label == "Save")
        #expect(renderedBuffer(button, width: 20, height: 1).text(row: 0) == "[ Save ]")
    }

    @Test func viewLabelRendersInsideBrackets() {
        let button = Button(action: {}) {
            HStack(spacing: 1) {
                Text("Save").bold()
                Text("file")
            }
        }
        #expect(renderedBuffer(button, width: 20, height: 1).text(row: 0) == "[ Save file ]")
        #expect(button.label == "")
    }

    @Test func multilineLabelKeepsItsHeightWithBracketsOnTop() {
        let button = Button(action: {}) {
            VStack {
                Text("Save")
                Text("file")
            }
        }
        let buffer = renderedBuffer(button, width: 20, height: 3)
        #expect(buffer.rowTexts == ["[ Save ]", "  file", ""])
    }

    @Test func destructiveLabelsUseTheThemesError() {
        let theme = ButtonTestTheme()
        let stringBuffer = renderedBuffer(Button("Delete", role: .destructive) {},
                                          width: 20, height: 1, theme: theme)
        let viewBuffer = renderedBuffer(Button(role: .destructive, action: {}) { Text("Delete") },
                                        width: 20, height: 1, theme: theme)
        for column in 0..<10 {
            #expect(stringBuffer[column, 0].style.foreground == theme.error)
            #expect(viewBuffer[column, 0].style.foreground == theme.error)
        }
    }

    @Test(arguments: [false, true], [false, true])
    func labelActivationAndDisabledBehavior(disabled: Bool, usesViewLabel: Bool) {
        var presses = 0
        let button = (usesViewLabel
            ? Button(role: .destructive, action: { presses += 1 }) { Text("Delete") }
            : Button("Delete") { presses += 1 })
            .disabled(disabled)
        let graph = AttributeGraph()
        let engine = FocusEngine()
        var environment = EnvironmentValues()
        environment.theme = ButtonTestTheme()
        GraphContext.$currentFocusEngine.withValue(engine) {
            GraphContext.$currentEnvironment.withValue(environment) {
                graph.update(from: button)
            }
        }
        engine.rebuildIndex(root: graph.root!)
        engine.focusNext()
        var buffer = CellBuffer(width: 20, height: 1)
        GraphRenderer.render(graph.root!, into: &buffer,
                             context: RenderContext(rect: Rect(x: 0, y: 0, width: 20, height: 1)))
        _ = engine.routeKeyEvent(KeyEvent(key: .enter), root: graph.root!)
        #expect(presses == (disabled ? 0 : 1))
        _ = engine.routeKeyEvent(KeyEvent(key: .character(" ")), root: graph.root!)
        #expect(presses == (disabled ? 0 : 2))
        engine.handleMouseClick(x: 2, y: 0, root: graph.root!)
        #expect(presses == (disabled ? 0 : 3))
        if disabled {
            #expect(buffer[2, 0].style.foreground == environment.theme.foregroundMuted)
        }
    }

    @Test func cancelDoesNotConsumeEscape() {
        var presses = 0
        let graph = AttributeGraph()
        let engine = FocusEngine()
        GraphContext.$currentFocusEngine.withValue(engine) {
            graph.update(from: Button("Cancel", role: .cancel) { presses += 1 })
        }
        engine.rebuildIndex(root: graph.root!)
        engine.focusNext()
        #expect(!engine.routeKeyEvent(KeyEvent(key: .escape), root: graph.root!))
        #expect(presses == 0)
    }
}
