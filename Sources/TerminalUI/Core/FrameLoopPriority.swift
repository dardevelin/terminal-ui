/// The priority the frame loop runs at, above the default an app's tasks
/// start with, and the one the framework's own work off the screen's path
/// runs at, below it.
///
/// A main-actor task that suspends — the loop's yield each pass, its wait
/// for a wake, a sleep — is resumed through the cooperative pool at its own
/// priority before it runs on the main thread again. When work at the
/// loop's priority held every pool thread, the loop's resumption queued
/// behind it, and the app drew one frame in the seconds the work took: on a
/// two-core server, two busy tasks froze the screen. The loop runs at
/// user-initiated priority, where Apple platforms run what a user waits on,
/// and what it starts inherits that: a `.task`, a cursor flash, a handler's
/// `Task`. Work that decodes or computes for many frames — a map's tiles —
/// is started at ``background``, so it fills the pool without holding the
/// loop; an app does the same with its own, at a lower priority or detached.
package enum FrameLoopPriority {
    package static let value: TaskPriority = .userInitiated
    package static let background: TaskPriority = .utility

    /// Runs `body` on the main actor at the loop's priority, as the caller's
    /// would: a cancel of the caller reaches it, its error is the caller's,
    /// and it sees the caller's task-locals. A task of its own, since a
    /// task's priority is set as it starts; Swift 6.2's isolation checker
    /// rejects the task group that would make it a child.
    @MainActor
    package static func run<Result: Sendable>(
        _ body: @escaping @MainActor () async throws -> Result
    ) async throws -> Result {
        let task = Task(priority: value) { try await body() }
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }
}
