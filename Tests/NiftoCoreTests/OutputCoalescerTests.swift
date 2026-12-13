// SPDX-License-Identifier: GPL-3.0-or-later

import Testing

@testable import NiftoCore

@MainActor
@Suite("OutputCoalescer", .timeLimit(.minutes(1)))
struct OutputCoalescerTests {

    /// Collects what the coalescer delivers, with the time of each delivery.
    private final class Deliveries {
        var texts: [String] = []
        var times: [ContinuousClock.Instant] = []
    }

    /// A chunk delivered twice would print its lines twice in the output panel.
    @Test func deliversEachChunkOnceInOrder() {
        let deliveries = Deliveries()
        let coalescer = OutputCoalescer { deliveries.texts.append($0) }

        coalescer.add("a")
        coalescer.add("b")
        coalescer.flush()
        coalescer.add("c")
        coalescer.flush()
        coalescer.flush()

        #expect(deliveries.texts == ["ab", "c"])
    }

    /// The point of the coalescer: however many chunks arrive, the UI is updated at most
    /// once per interval. A chunk added right after a delivery waits for the next interval.
    @Test func deliversAtMostOncePerInterval() async throws {
        let interval = Duration.milliseconds(100)
        let deliveries = Deliveries()
        var coalescer: OutputCoalescer?
        coalescer = OutputCoalescer(interval: interval) { text in
            deliveries.texts.append(text)
            deliveries.times.append(.now)
            if deliveries.texts.count == 1 { coalescer?.add("c") }
        }

        coalescer?.add("a")
        coalescer?.add("b")
        for _ in 0..<100 where deliveries.texts.count < 2 { try await Task.sleep(for: .milliseconds(20)) }

        #expect(deliveries.texts == ["ab", "c"])
        if deliveries.times.count == 2 {
            #expect(deliveries.times[1] - deliveries.times[0] >= interval)
        }
    }
}
