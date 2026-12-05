@testable import TerminalUI

/// A view drawn as a running app draws it — laid out, rendered, its focus
/// index rebuilt — with the pointer and keyboard driven through the
/// engine the runtime uses.
@MainActor
final class PointerScreen {
    let engine = FocusEngine()
    let graph = AttributeGraph()
    let width: Int
    let height: Int
    private(set) var buffer: CellBuffer

    init(width: Int = 20, height: Int = 6, _ view: some TerminalView) {
        self.width = width
        self.height = height
        buffer = CellBuffer(width: width, height: height)
        GraphContext.$currentFocusEngine.withValue(engine) { graph.update(from: view) }
        draw()
    }

    var root: AttributeNode { graph.root! }

    /// Every row as text, trailing blanks dropped.
    var rows: [String] { buffer.rowTexts }

    func draw() {
        buffer = CellBuffer(width: width, height: height)
        let rect = Rect(x: 0, y: 0, width: width, height: height)
        Layout.measureAndPlace(graph: root, in: rect)
        GraphContext.$currentFocusEngine.withValue(engine) {
            GraphRenderer.render(root, into: &buffer, context: RenderContext(rect: rect))
        }
        engine.reindex(root)
    }

    func click(_ x: Int, _ y: Int) {
        engine.handleMouseClick(x: x, y: y, root: root)
    }

    func move(_ x: Int, _ y: Int) {
        engine.applyMouseMove(x: x, y: y, root: root, policy: .clickToLock)
    }

    /// The focused node, nil when nothing holds focus.
    var focused: AttributeNode? {
        engine.keyboardFocusID.flatMap { engine.findNode(id: $0, in: root) }
    }

    /// The first text in the focused view, nil when nothing holds focus.
    var focusedText: String? { focused.flatMap(Self.text(in:)) }

    /// Moves focus as Tab does.
    func tab() { engine.focusNext() }

    private static func text(in node: AttributeNode) -> String? {
        if case .primitive(.text(let spans)) = node.kind { return spans.map(\.text).joined() }
        return node.children.lazy.compactMap { text(in: $0) }.first
    }

    /// The deepest text under (x, y) as the inspector and `swtui ctl probe`
    /// report it, nil over anything else.
    func probedText(_ x: Int, _ y: Int) -> String? {
        guard let node = HitTest.nodeAt(x: x, y: y, root: root)?.node,
              case .primitive(.text(let spans)) = node.kind else { return nil }
        return spans.map(\.text).joined()
    }
}

/// Counts what a handler under test was asked to do.
@MainActor
final class PressCount {
    var count = 0
    func increment() { count += 1 }
}
