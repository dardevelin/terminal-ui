import Foundation
import Synchronization
import Testing
@testable import TerminalUI

// `.colorCycle` draws its content and moves colours over it: these tests set
// the clock by hand and draw as the frame loop does.

private let red = Color.rgb(255, 0, 0)
private let blue = Color.rgb(0, 0, 255)
private let green = Color.rgb(0, 255, 0)

private final class ManualClock: Sendable {
    private let current = Mutex(Date(timeIntervalSinceReferenceDate: 1_000_000))
    var now: Date { current.withLock { $0 } }
    func advance(by seconds: TimeInterval) { current.withLock { $0 = $0.addingTimeInterval(seconds) } }
}

@MainActor
private final class Screen {
    let graph = AttributeGraph()
    let clock = ManualClock()
    let scheduler: TimelineScheduler
    let size: Size
    private let environment: EnvironmentValues

    init(width: Int, height: Int = 1) {
        let clock = clock
        size = Size(width: width, height: height)
        scheduler = TimelineScheduler(inbox: graph.invalidationInbox, wake: nil, now: { clock.now })
        var environment = EnvironmentValues()
        environment.timelineScheduler = scheduler
        self.environment = environment
    }

    func show(_ view: some TerminalView) -> [Cell] {
        GraphContext.$currentEnvironment.withValue(environment) { _ = graph.update(from: view) }
        return draw()
    }

    /// What is due is posted and drained, as a pass of the loop does; whether
    /// it asked for a frame.
    func pass() -> Bool {
        scheduler.postDue()
        return GraphContext.$currentEnvironment.withValue(environment) { graph.drain() }
    }

    func draw() -> [Cell] {
        var buffer = CellBuffer(width: size.width, height: size.height)
        let rect = Rect(x: 0, y: 0, width: size.width, height: size.height)
        GraphContext.$currentEnvironment.withValue(environment) {
            guard let root = graph.root else { return }
            Layout.measureAndPlace(graph: root, in: rect)
            GraphRenderer.render(root, into: &buffer, context: RenderContext(rect: rect))
        }
        return buffer.cells(in: rect)
    }
}

/// Counts the bodies run.
private final class Runs: Sendable {
    let count = Atomic(0)
}

private struct Counted: TerminalView {
    let runs: Runs
    var body: some TerminalView {
        runs.count.add(1, ordering: .relaxed)
        return Text("abcd")
    }
}

@Suite("Colour cycling")
@MainActor
struct ColorCycleTests {

    @Test func theColoursMoveAndTheCharactersStay() {
        let screen = Screen(width: 8)
        let view = Text("abcdefgh").colorCycle(through: [red, blue], wavelength: 8, period: 8)
        let first = screen.show(view)
        #expect(String(first.map(\.character)) == "abcdefgh")
        #expect(first[0].style.foreground == red && first[4].style.foreground == blue, "the ring lies along the text")
        #expect(first[2].style.foreground != red && first[2].style.foreground != blue, "blended between")

        screen.clock.advance(by: 1)
        #expect(screen.pass(), "a step later there is a frame to draw")
        let second = screen.draw()
        #expect(String(second.map(\.character)) == "abcdefgh")
        #expect(second[1].style.foreground == red && second[5].style.foreground == blue, "a cell on")
        #expect(second[0].style.foreground == first[7].style.foreground, "and round again")
    }

    @Test func aNegativePeriodMovesThemBack() {
        let screen = Screen(width: 8)
        _ = screen.show(Text("abcdefgh").colorCycle(through: [red, blue], wavelength: 8, period: -8))
        screen.clock.advance(by: 1)
        _ = screen.pass()
        #expect(screen.draw()[7].style.foreground == red)
    }

    @Test func noBodyRunsAsTheyMove() {
        let screen = Screen(width: 4), runs = Runs()
        _ = screen.show(Counted(runs: runs).colorCycle(through: [red, blue]))
        for _ in 0..<5 {
            screen.clock.advance(by: 0.5)
            #expect(screen.pass())
            _ = screen.draw()
        }
        #expect(runs.count.load(ordering: .relaxed) == 1)
    }

    @Test func pausedTheyHoldAndAskForNothing() {
        let screen = Screen(width: 8)
        func view(paused: Bool) -> some TerminalView {
            Text("abcdefgh").colorCycle(through: [red, blue], wavelength: 8, period: 8, paused: paused)
        }
        _ = screen.show(view(paused: false))
        screen.clock.advance(by: 2)
        let held = screen.show(view(paused: false))
        #expect(held[2].style.foreground == red)
        #expect(screen.show(view(paused: true)) == held)
        #expect(screen.scheduler.nextDate == nil, "an idle app stays idle")
        screen.clock.advance(by: 3)
        #expect(screen.show(view(paused: false)) == held, "it goes on from where it was held")
        screen.clock.advance(by: 1)
        #expect(screen.show(view(paused: false))[3].style.foreground == red)
    }

    @Test(arguments: [[Color](), [red]])
    func fewerThanTwoColoursAreStill(colors: [Color]) {
        let screen = Screen(width: 2)
        let cells = screen.show(Text("ab").foreground(green).colorCycle(through: colors))
        #expect(cells.allSatisfy { $0.style.foreground == colors.first ?? green })
        #expect(screen.scheduler.nextDate == nil)
    }

    @Test(arguments: [0, .infinity, .nan] as [Double])
    func aPeriodThatIsNoTimeIsStill(period: Double) {
        let screen = Screen(width: 2)
        #expect(screen.show(Text("ab").colorCycle(through: [red, blue], period: period))[0].style.foreground == red)
        #expect(screen.scheduler.nextDate == nil)
    }

    @Test func oneColourIsReplacedAndTheOthersKept() {
        let screen = Screen(width: 4)
        let cells = screen.show(HStack(spacing: 0) {
            Text("a").foreground(green)
            Text("b").foreground(blue)
            Text(" ").background(green)
            Text("c")
        }.colorCycle(green, through: [red]))
        #expect(cells[0].style.foreground == red)
        #expect(cells[1].style.foreground == blue)
        #expect(cells[2].style.background == red)
        #expect(cells[3].style.foreground != red)
    }

    @Test func aWideCharacterIsOneColourAndTheRowsMayCarryThem() {
        let wide = Screen(width: 4).show(Text("漢字").colorCycle(through: [red, blue], wavelength: 4))
        #expect(wide[0].style == wide[1].style && wide[2].style == wide[3].style)
        #expect(wide[0].character == "漢" && wide[1].isContinuation)

        let rows = Screen(width: 2, height: 2).show(VStack(spacing: 0) { Text("ab"); Text("cd") }
            .colorCycle(through: [red, blue], wavelength: 2, axis: .vertical))
        #expect(rows[0].style == rows[1].style && rows[0].style.foreground == red)
        #expect(rows[2].style.foreground == blue)
    }

    @Test func whatLiesBeneathKeepsItsColour() {
        let cells = Screen(width: 4).show(ZStack(alignment: .topLeading) {
            Text("wxyz").foreground(green)
            Text("ab").colorCycle(through: [red])
        })
        #expect(String(cells.map(\.character)) == "abyz")
        #expect(cells.map(\.style.foreground) == [red, red, green, green])
    }
}
