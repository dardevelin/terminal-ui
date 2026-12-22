import Testing
@testable import TerminalUI

// The view's window is counted in rows, `@@` headers among them, and its
// cursor in lines, headers left out. Compared with each other, the cursor
// left the window by one row for every header above it.

@Suite("HunkDiffView keeps its cursor in view")
@MainActor
struct HunkDiffViewScrollTests {

    private final class Model {
        var hunks: [HunkDiff.Hunk]
        var selected: [Int] = []
        init(_ counts: [Int]) { hunks = Model.hunks(counts) }

        static func hunks(_ counts: [Int]) -> [HunkDiff.Hunk] {
            var next = 0
            return counts.map { count in
                let lines = (next..<(next + count)).map {
                    HunkDiff.Line(type: .context, content: "line \($0)", oldLineNo: $0 + 1, newLineNo: $0 + 1)
                }
                defer { next += count }
                return HunkDiff.Hunk(oldStart: next + 1, newStart: next + 1, lines: lines)
            }
        }
    }

    private func screen(_ model: Model, visible: Int) -> KeyScreen<HunkDiffView> {
        let screen = KeyScreen(width: 40, height: visible + 1) {
            HunkDiffView(hunks: model.hunks, fileName: "f", visibleCount: visible,
                         onLineSelect: { model.selected.append($0) })
        }
        screen.tab()
        return screen
    }

    /// The line the drawn cursor is on, or nil when no cursor is drawn.
    private func cursorLine(_ screen: KeyScreen<HunkDiffView>) -> Int? {
        screen.rows.first { $0.hasPrefix("▸") }?.split(separator: " ").last.flatMap { Int($0) }
    }

    @Test("Every line is reached with the cursor drawn on it, down and back up")
    func walking() {
        let model = Model([3, 3, 3])
        let screen = screen(model, visible: 4)
        #expect(cursorLine(screen) == 0)
        for line in 1...8 {
            screen.press(.down)
            #expect(cursorLine(screen) == line)
        }
        for line in (0...7).reversed() {
            screen.press(.up)
            #expect(cursorLine(screen) == line)
        }
        #expect(screen.rows[1].hasPrefix("@@ -1,3"), "the first header comes back with the first line")
    }

    @Test("Paging and the ends keep the cursor in view")
    func jumping() {
        let screen = screen(Model([2, 2, 2, 2]), visible: 3)
        screen.press(.end)
        #expect(cursorLine(screen) == 7)
        screen.press(.pageUp)
        #expect(cursorLine(screen) == 4)
        #expect(screen.rows[1].hasPrefix("@@ -5,2"), "a hunk's first line is shown under its header")
        screen.press(.home)
        #expect(cursorLine(screen) == 0)
        screen.press(.pageDown)
        #expect(cursorLine(screen) == 3)
    }

    @Test("A window of one row shows the cursor's line")
    func oneRow() {
        let screen = screen(Model([1, 1]), visible: 1)
        #expect(cursorLine(screen) == 0)
        screen.press(.down)
        #expect(cursorLine(screen) == 1)
        screen.press(.up)
        #expect(cursorLine(screen) == 0)
    }

    @Test("A list that shrank under the window shows its end, the cursor on its last line")
    func shrinking() {
        let model = Model([20])
        let screen = screen(model, visible: 4)
        screen.press(.end)
        model.hunks = Model.hunks([2, 3])
        screen.frame()
        #expect(cursorLine(screen) == 4)
        #expect(screen.rows[4].hasSuffix("line 4"))
        screen.press(.up)
        #expect(cursorLine(screen) == 3)
        #expect(model.selected.last == 3)
    }
}
