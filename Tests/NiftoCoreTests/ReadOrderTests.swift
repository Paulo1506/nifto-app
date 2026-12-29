// SPDX-License-Identifier: GPL-3.0-or-later

import NiftoCore
import Testing

@Suite("ReadOrder")
struct ReadOrderTests {

    @Test func anOlderReadShowsOnlyBeforeTheNewerOne() {
        var reads = ReadOrder()
        let (first, second, third) = (reads.start(), reads.start(), reads.start())

        let shown = [first, third, second].map { reads.canShow($0) }

        #expect(shown == [true, true, false])
    }

    @Test func aDroppedReadNeverShows() {
        var reads = ReadOrder()
        let dropped = reads.start()
        reads.dropStarted()
        let next = reads.start()

        let shown = [dropped, next].map { reads.canShow($0) }

        #expect(shown == [false, true])
    }

    @Test func aReadWaitsUntilANewerAnswerShows() {
        var reads = ReadOrder()
        #expect(!reads.hasStarted)
        #expect(!reads.isWaiting)

        _ = reads.start()
        let newest = reads.start()
        #expect(reads.hasStarted)
        #expect(reads.isWaiting)

        _ = reads.canShow(newest)
        #expect(!reads.isWaiting)
        #expect(reads.hasStarted)
    }
}
