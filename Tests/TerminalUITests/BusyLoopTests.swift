import Testing
@testable import TerminalUI

// The frame loop runs on the main actor, and with work waiting nothing in a
// pass suspended: the wait for work returned at once, a `.capped` frame
// longer than its interval left no sleep, and `.onDemand` never sleeps. Every
// other job on the main actor — a `.task` body, a cursor flash going out —
// waited for the loop to fall idle, which a busy app never did.
//
// These drive the loop's pause directly, from the main actor as the loop
// does, and await nothing else between starting the job and checking it ran:
// any other suspension would give the job the turn the pause is meant to.
// The pause is on the main actor for the same reason. Declared nonisolated
// (its `hasWork` made `@MainActor` to compile), its call hops off the main
// actor, and that hop alone lets the job run: every test here then passes
// with both of the pause's yields removed.
//
// And at the loop's priority, as the runtime runs them (`FrameLoopPriority`):
// at the test's default, every resumption queued behind the rest of the
// suite for a pool thread, and on CI's three-core sanitizer runner the flash
// test made two passes in two minutes.

@MainActor
private final class Flag {
    var value = false
}

@MainActor
private final class Looks {
    var taken = 0
}

@Suite("A busy frame loop lets the main actor's other work run")
@MainActor
struct BusyLoopTests {

    /// Passes enough for a job queued before the first to have had its turn
    /// many times over.
    private static let passLimit = 100

    @Test("A task started while every pass has work runs",
          arguments: [RenderMode.onDemand, .fps60, .uncapped])
    func aTaskRunsWhileEveryPassHasWork(renderMode: RenderMode) async throws {
        let taskRan = try await FrameLoopPriority.run {
            let pacing = FramePacing(renderMode: renderMode, wake: WakeSignal())
            // A pass that began long ago, as one that outran its interval: a
            // capped pause has none of it left to sleep.
            let frameStart = ContinuousClock.now - .seconds(1)
            let ran = Flag()
            Task { @MainActor in ran.value = true }
            var passes = 0
            while !ran.value && passes < Self.passLimit {
                await pacing.awaitNextPass(after: frameStart) { true }
                passes += 1
            }
            return ran.value
        }
        #expect(taskRan, "a main-actor task never ran in \(Self.passLimit) passes that each had work")
    }

    /// The flash goes out after a sleep and a turn on the main actor, so
    /// the wait for it is counted in looks taken the same way — a sleep,
    /// then a turn — not read off the clock: on CI's three-core sanitizer
    /// runner the main actor is the whole suite's, and sixty seconds of it
    /// went by with the flash's turn still queued behind other tests.
    /// A loop that gave the main actor's other jobs no turn starves the
    /// looks too, and runs out of passes instead, which it does at once.
    @Test("A cursor flash goes out while every pass has work")
    func aCursorFlashGoesOutWhileEveryPassHasWork() async throws {
        let (wentOut, looksTaken) = try await FrameLoopPriority.run {
            let pacing = FramePacing(renderMode: .onDemand, wake: WakeSignal())
            let frameStart = ContinuousClock.now - .seconds(1)
            let flash = CursorFlash(duration: .milliseconds(10))
            let looks = Looks()
            flash.light()
            flash.frameDrawn()
            let looking = Task { @MainActor in
                while looks.taken < eventualLooks {
                    try? await Task.sleep(for: eventualPollInterval)
                    looks.taken += 1
                }
            }
            var passesSinceALook = 0, lastLook = 0
            while flash.isLit && looks.taken < eventualLooks && passesSinceALook < Self.passesWithoutALook {
                await pacing.awaitNextPass(after: frameStart) { true }
                passesSinceALook = looks.taken == lastLook ? passesSinceALook + 1 : 0
                lastLook = looks.taken
            }
            looking.cancel()
            return (!flash.isLit, looks.taken)
        }
        #expect(wentOut, "the flash stayed lit through \(looksTaken) looks of passes that each had work")
    }

    /// Passes with no look between them before the loop is said to starve
    /// the main actor: a look waits a sleep, which no number of passes
    /// that each give the main actor a turn outlasts, and a loop that gives
    /// none runs this many in milliseconds.
    private static let passesWithoutALook = 1_000_000

    @Test("With nothing to do, it waits for a wake")
    func withNothingToDoItWaitsForAWake() async {
        let wake = WakeSignal()
        let pacing = FramePacing(renderMode: .onDemand, wake: wake)
        let hasWork = Flag()
        let returned = Flag()
        let pace = Task { @MainActor in
            await pacing.awaitNextPass(after: .now) { hasWork.value }
            returned.value = true
        }
        // Each yield hands the main actor to the pace, which runs until it
        // suspends: a pause that did not wait would have returned well
        // within these, with no clock involved.
        for _ in 0..<Self.passLimit {
            await Task.yield()
        }
        #expect(!returned.value, "the pause returned with nothing to do and no wake")
        hasWork.value = true
        wake.wake()
        #expect(await finishesEventually { await pace.value },
                "a wake with work waiting did not end the pause")
    }
}
