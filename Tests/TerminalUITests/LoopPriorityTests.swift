import Foundation
import Synchronization
import Testing
@testable import TerminalUI

// A main-actor task that suspends is resumed through the cooperative pool,
// at its own priority, before it runs on the main thread again: a yield, a
// sleep and a continuation all take a pool thread for the hop. With every
// thread busy at the same priority, the hop waits for one to come free, and
// a frame loop at the default priority made one pass in the seconds an
// app's own work held the pool — on macOS and Linux alike. These fill the
// pool with work at that default and hold the loop to running through it.

/// Work that keeps cooperative threads busy without suspending, as an app's
/// decoding or meshing does, until told to stop or its limit runs out.
///
/// The test stops it as soon as the loop has made its passes, so the limit
/// bounds only a loop that waits behind it. It is not a budget the loop
/// races: with the machine shared — every other test, Thread Sanitizer,
/// other builds — a loop at the right priority took more than five seconds
/// for its passes, and a deadline that short failed it.
private final class PoolLoad: Sendable {
    private let running = Atomic<Int>(0)
    private let stopped = Atomic<Bool>(false)
    private let outlasted = Atomic<Bool>(false)
    private let threads = ProcessInfo.processInfo.activeProcessorCount

    /// How long the load holds the pool when nothing stops it: what a loop
    /// that waits behind it waits, and so how long a failing run takes.
    static let limit = eventualLimit
    /// How long the load must go without taking another thread before it
    /// has all it will get. A pool narrower than the processor count (a
    /// Linux container's CPU set) never runs every task of it.
    static let settled: Duration = .milliseconds(50)
    /// The most the wait for that takes.
    static let takeover: Duration = .seconds(1)

    func start() -> [Task<Void, Never>] {
        (0..<threads).map { _ in
            Task.detached(priority: .medium) { [self] in
                running.add(1, ordering: .relaxed)
                defer { running.subtract(1, ordering: .relaxed) }
                let end = ContinuousClock.now + Self.limit
                while !stopped.load(ordering: .relaxed) {
                    if ContinuousClock.now >= end {
                        outlasted.store(true, ordering: .relaxed)
                        return
                    }
                }
            }
        }
    }

    /// Spins, never suspending — a suspension is what waits behind the
    /// load — until the load runs on every thread, takes no more, or the
    /// takeover is over.
    func awaitTakeover() {
        let end = ContinuousClock.now + Self.takeover
        var seen = 0
        var grew = ContinuousClock.now
        while seen < threads && ContinuousClock.now < end && ContinuousClock.now - grew < Self.settled {
            let now = running.load(ordering: .relaxed)
            if now > seen { seen = now; grew = .now }
        }
    }

    /// Whether some of the load ran out its limit before it was stopped.
    var ranOut: Bool { outlasted.load(ordering: .relaxed) }

    func stop() { stopped.store(true, ordering: .relaxed) }
}

@Suite("The frame loop runs above the default priority")
@MainActor
struct LoopPriorityTests {
    private static let passes = 100

    @Test("The loop's priority is above the default an app's tasks start with")
    func theLoopRunsAboveTheDefault() async throws {
        let priority = try await FrameLoopPriority.run { Task.currentPriority }
        #expect(priority == FrameLoopPriority.value)
        #expect(FrameLoopPriority.value > .medium)
    }

    @Test("The loop keeps passing while an app's own work fills the pool")
    func theLoopPassesThroughAFullPool() async throws {
        let load = PoolLoad()
        let tasks = load.start()
        let passed = try await FrameLoopPriority.run {
            load.awaitTakeover()
            let pacing = FramePacing(renderMode: .onDemand, wake: WakeSignal())
            for _ in 0..<Self.passes {
                await pacing.awaitNextPass(after: .now) { true }
            }
            let throughTheLoad = !load.ranOut
            load.stop()
            return throughTheLoad
        }
        for task in tasks { await task.value }
        #expect(passed, "\(Self.passes) passes waited behind \(PoolLoad.limit) of default-priority work")
    }

    @Test("The loop's body is the caller's child: a cancel reaches it, an error leaves it")
    func theLoopIsAChildOfItsCaller() async {
        struct Refused: Error {}
        await #expect(throws: Refused.self) {
            try await FrameLoopPriority.run { throw Refused() }
        }
        let caller = Task { @MainActor in
            try await FrameLoopPriority.run {
                while !Task.isCancelled { await Task.yield() }
            }
        }
        caller.cancel()
        #expect(await finishesEventually { _ = try? await caller.value },
                "a cancel of the caller never reached the loop's body")
    }

    @TaskLocal private static var marker = 0

    @Test("The loop's body sees the caller's task-locals")
    func theLoopSeesTaskLocals() async throws {
        let seen = try await Self.$marker.withValue(7) {
            try await FrameLoopPriority.run { Self.marker }
        }
        #expect(seen == 7)
    }
}
