// SPDX-License-Identifier: GPL-3.0-or-later

import NiftoCore
import SwiftUI

struct BrewStopButton: View {
    let session: BrewSession

    /// What the app asked when Stop was clicked. Kept after the alert closes, so its title does
    /// not go blank while the alert fades out.
    @State private var question: BrewStopQuestion?
    @State private var asks = false

    /// The question for the command running now: within one action (cleanup, then unused
    /// dependencies) the alert stays open while the command under it changes, and must name
    /// the one Stop would interrupt.
    private var shownQuestion: BrewStopQuestion? {
        session.runningWrite.flatMap { BrewStopQuestion($0.action) } ?? question
    }

    var body: some View {
        Button(session.isStopping ? "Stopping…" : "Stop") {
            guard let write = session.runningWrite else { return }
            question = BrewStopQuestion(write.action)
            if question == nil {
                session.cancel()
            } else {
                asks = true
            }
        }
        .disabled(session.isStopping)
        .help(Text("Stops the running command, as Control-C would in Terminal"))
        // Destructive: stopping may leave a package half done, which the user did not choose. SwiftUI then makes no
        // button the default, so Return does not stop brew before the message is read (HIG › Alerts).
        .alert(
            shownQuestion?.title ?? "",
            // Gone by itself once nothing runs any more. It stays while one action runs its
            // commands one after the other (cleanup, then unused dependencies): Stop then stops
            // the one running, and the action does not go on.
            isPresented: Binding(get: { asks && session.isRunning }, set: { asks = $0 })
        ) {
            Button("Stop", role: .destructive) { session.cancel() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(verbatim: shownQuestion?.message ?? "")
        }
    }
}
