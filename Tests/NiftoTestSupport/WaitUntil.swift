// SPDX-License-Identifier: GPL-3.0-or-later

/// Waits until `condition` holds, checking every 10 ms, and fails the wait after `attempts`
/// checks (5 s by default).
///
/// A test that stops a command waits for a sign from the command itself (the fake brew logged
/// its call, a script printed "ready" after setting its traps), never for a fixed delay: a
/// cancel that lands too early stops nothing, and the test passes for the wrong reason.
/// Returns whether the condition held, for `#require`. Runs on the caller's actor
/// (`nonsending`), so the condition may read main-actor state.
nonisolated(nonsending) public func waitUntil(attempts: Int = 500, _ condition: () -> Bool) async throws -> Bool {
    for _ in 0..<attempts where !condition() {
        try await Task.sleep(for: .milliseconds(10))
    }
    return condition()
}
