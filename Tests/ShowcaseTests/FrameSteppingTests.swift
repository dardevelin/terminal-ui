import Foundation
import Testing
@testable import Showcase

/// A recording steps the programme a frame at a time, so every frame it
/// keeps is one of the app's own, at the moment its timeline names, however
/// long a debug build takes to draw it; and it pins the clock the Canvas
/// chapter shows, so two recordings draw the same time.
@Suite struct FrameSteppingTests {
    static let interval = ShowcaseView.frameInterval
    static let launch = Date(timeIntervalSince1970: 1_000_000)

    @Test func aStepPausesAndMovesToTheNextFrame() {
        let state = ShowcaseState(programme: [.scene], look: .dark, start: Self.launch)
        // A third of a frame past the fifth.
        let now = Self.launch.addingTimeInterval(5.3 * Self.interval)
        state.stepFrame(by: 1, now: now)
        #expect(state.isPaused)
        #expect(state.elapsed(at: now.addingTimeInterval(10)) == 6 * Self.interval)
    }

    @Test func stepsLandOnTheFramesTheTimelineNamesExactly() {
        let state = ShowcaseState(programme: [.scene], look: .dark, start: Self.launch)
        state.togglePause(now: Self.launch)
        for frame in 1...400 {
            state.stepFrame(by: 1)
            #expect(state.elapsed(at: Self.launch) == Double(frame) * Self.interval, "frame \(frame)")
        }
    }

    @Test func aStepBackGoesToTheFrameBefore() {
        let state = ShowcaseState(programme: [.scene], look: .dark, start: Self.launch)
        state.togglePause(now: Self.launch.addingTimeInterval(10 * Self.interval))
        state.stepFrame(by: -1)
        #expect(state.elapsed(at: Self.launch) == 9 * Self.interval)
    }

    @Test func aStepAtTheSlowerPaceIsStillOneFrameOfTheProgramme() {
        let state = ShowcaseState(programme: [.canvas], look: .dark, pace: 0.125, start: Self.launch)
        state.togglePause(now: Self.launch)
        state.stepFrame(by: 3)
        #expect(state.elapsed(at: Self.launch) == 3 * Self.interval)
    }

    @Test func aSteppedFilmAtItsOwnFrameRateLandsOnItsFrames() {
        let interval = 0.06
        let state = ShowcaseState(programme: [.scene], look: .dark, start: Self.launch, frameInterval: interval)
        state.togglePause(now: Self.launch)
        for frame in 1...300 {
            state.stepFrame(by: 1)
            #expect(state.elapsed(at: Self.launch) == Double(frame) * interval, "frame \(frame)")
        }
    }

    @Test func theLaunchReadsTheFrameRate() {
        #expect(Launch.frameInterval(environment: [:]) == ShowcaseView.frameInterval)
        #expect(Launch.frameInterval(environment: [Launch.frameRateVariable: "12.5"]) == 0.08)
        #expect(Launch.frameInterval(environment: [Launch.frameRateVariable: "0"]) == ShowcaseView.frameInterval)
        #expect(Launch.frameInterval(environment: [Launch.frameRateVariable: "fast"]) == ShowcaseView.frameInterval)
    }

    @Test func thePinnedClockShowsItsTimeAtTheProgrammesStart() {
        let pinned = Date(timeIntervalSince1970: 36_510)
        let state = ShowcaseState(programme: [.canvas], look: .dark, start: Self.launch, clockStart: pinned)
        state.togglePause(now: Self.launch)
        state.stepFrame(by: 20)
        #expect(state.clock(at: Date()) == pinned.addingTimeInterval(20 * Self.interval))
    }

    @Test func withoutAPinTheClockKeepsTheWallClocksTime() {
        let state = ShowcaseState(programme: [.canvas], look: .dark, start: Self.launch)
        let now = Self.launch.addingTimeInterval(42)
        #expect(state.clock(at: now) == now)
    }

    @Test func theLaunchReadsThePinnedClockAsAnInstant() {
        let environment = [Launch.clockVariable: "1970-01-01T10:08:30Z"]
        #expect(Launch.clockStart(environment: environment) == Date(timeIntervalSince1970: 36_510))
        #expect(Launch.clockStart(environment: [:]) == nil)
        #expect(Launch.clockStart(environment: [Launch.clockVariable: "ten past ten"]) == nil)
    }
}
