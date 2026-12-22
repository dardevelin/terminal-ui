@testable import TerminalUI

/// A view drawn and driven by keys as the runtime does: each key goes to the
/// focused view and up, then to the action bindings — the `.actions` around
/// focus, the window's keyboard shortcuts, the framework's defaults — and a
/// frame is drawn after it.
@MainActor
final class KeyScreen<V: TerminalView> {
    let engine = FocusEngine()
    let graph = AttributeGraph()
    private let view: () -> V
    private let width: Int
    private let height: Int
    /// Times the framework's Escape default (dismiss or quit) ran.
    private(set) var frameworkEscapes = 0
    /// Times the framework's Ctrl+C default (quit) ran.
    private(set) var frameworkQuits = 0
    /// The last frame drawn, one string per line.
    private(set) var rows: [String] = []

    init(width: Int = 40, height: Int = 10, _ view: @escaping () -> V) {
        self.view = view
        self.width = width
        self.height = height
        frame()
    }

    func frame() {
        engine.clearHandlers()
        var environment = EnvironmentValues()
        environment.focusedID = engine.keyboardFocusID
        var buffer = CellBuffer(width: width, height: height)
        let rect = Rect(x: 0, y: 0, width: width, height: height)
        GraphContext.$currentEnvironment.withValue(environment) {
            GraphContext.$currentFocusEngine.withValue(engine) {
                graph.focusMoved(to: engine.keyboardFocusID)
                graph.update(from: view())
                Layout.measureAndPlace(graph: graph.root!, in: rect)
                GraphRenderer.render(graph.root!, into: &buffer, context: RenderContext(rect: rect))
            }
        }
        engine.rebuildIndex(root: graph.root!)
        rows = buffer.rowTexts
    }

    /// Moves focus as Tab does, `count` times from where it is.
    func tab(_ count: Int = 1) {
        for _ in 0..<count { engine.focusNext() }
        frame()
    }

    /// Delivers one key and draws the frame after it; returns whether
    /// anything took the key.
    @discardableResult
    func press(_ key: Key, _ modifiers: KeyModifiers = []) -> Bool {
        press(KeyEvent(key: key, modifiers: modifiers))
    }

    /// Delivers `event`, as the parser made it, as ``press(_:_:)`` does.
    @discardableResult
    func press(_ event: KeyEvent) -> Bool {
        let taken = engine.deliver(event, root: graph.root) {
            ActionScope.frameworkDefaults(
                quit: { MainActor.assumeIsolated { self.frameworkQuits += 1 } },
                dismissOrQuit: { MainActor.assumeIsolated { self.frameworkEscapes += 1 } }
            )
        }
        frame()
        return taken
    }

    func type(_ text: String) {
        for character in text { press(.character(character)) }
    }
}

/// What a test's views did, in order.
@MainActor
final class EventLog {
    private(set) var entries: [String] = []
    func record(_ entry: String) { entries.append(entry) }
    func count(_ entry: String) -> Int { entries.filter { $0 == entry }.count }
}
