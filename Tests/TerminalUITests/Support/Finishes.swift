import Testing

/// How long a test waits for something that happens in its own time — a
/// task, a thread, a wake — before calling it a regression. A passing run
/// returns as soon as it happens, so only a regression ever waits this long.
/// A test that checks something does *not* happen within a time keeps that
/// time short: that is its point.
///
/// It is counted in looks, not read off a clock (``eventualLooks``). Every
/// test starts at once, and on CI's three-core runner under Thread
/// Sanitizer each resumption a task makes waits its turn behind the rest of
/// the suite: a wait of three resumptions against a sixty-second clock lost
/// whenever a turn took twenty, and no limit was long enough. Each look is
/// a sleep that waits its turn as the work does, so the limit stretches as
/// the work does, and is sixty seconds only on a machine with turns to spare.
let eventualLimit: Duration = .seconds(60)

/// How long a wait sleeps between looks.
let eventualPollInterval: Duration = .milliseconds(10)

/// How many looks a wait takes before it calls the thing a regression:
/// ``eventualLimit`` on a machine where a sleep takes what it asks for.
let eventualLooks = Int(eventualLimit / eventualPollInterval)

/// Whether `wait` finishes before ``eventualLimit``'s looks run out.
func finishesEventually(_ wait: @escaping @Sendable () async -> Void) async -> Bool {
    await race(wait) {
        for _ in 0..<eventualLooks {
            do { try await Task.sleep(for: eventualPollInterval) } catch { return }
        }
    }
}

/// Whether `wait` finishes within `limit` on the clock: for a test that
/// checks something does *not* happen, which a loaded machine only makes
/// less likely.
func finishes(within limit: Duration, _ wait: @escaping @Sendable () async -> Void) async -> Bool {
    await race(wait) { try? await Task.sleep(for: limit) }
}

/// Whether `condition` holds within ``eventualLimit``'s looks, doing
/// `eachLook` before each: what moves the work along, when the test drives
/// it. On the caller's actor, so both may touch what it owns.
func waitUntil(isolation: isolated (any Actor)? = #isolation,
               _ condition: () -> Bool, eachLook: () -> Void = {}) async -> Bool {
    for _ in 0..<eventualLooks {
        if condition() { return true }
        eachLook()
        try? await Task.sleep(for: eventualPollInterval)
    }
    return condition()
}

/// Whether `wait` ends before `timer` does.
private func race(_ wait: @escaping @Sendable () async -> Void,
                  timer: @escaping @Sendable () async -> Void) async -> Bool {
    await withTaskGroup(of: Bool.self) { group in
        group.addTask {
            await wait()
            return true
        }
        group.addTask {
            await timer()
            return false
        }
        let first = await group.next() ?? false
        group.cancelAll()
        return first
    }
}
