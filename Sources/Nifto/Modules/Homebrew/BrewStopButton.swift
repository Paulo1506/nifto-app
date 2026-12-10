// SPDX-License-Identifier: GPL-3.0-or-later

import NiftoCore
import SwiftUI

/// Stops the running brew command, after asking when stopping may leave something half done.
/// Lives on the Homebrew line above the package list, next to the running command, whether the
/// output is shown or not. HIG (Progress indicators): "When it's feasible, let people halt processing", with the
/// progress shown "in a consistent location".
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
        // While brew cleans up before it stops, which can take a few seconds, the button says so.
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
        // HIG (Alerts): "Always use the title 'Cancel' for a button that cancels an alert's
        // action", and it is not the default; Escape cancels. Stop has the destructive style, as
        // it may leave a package half done, which the user did not choose: SwiftUI then makes no
        // button the default, so Return does not stop brew before the message is read ("avoid
        // making any button the default button").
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
