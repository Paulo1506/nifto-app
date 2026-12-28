// SPDX-License-Identifier: GPL-3.0-or-later

import Testing

@testable import NiftoCore

@MainActor
@Suite("OutputCoalescer", .timeLimit(.minutes(1)))
struct OutputCoalescerTests {

    private final class Deliveries {
        var texts: [String] = []
        var times: [ContinuousClock.Instant] = []
    }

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
