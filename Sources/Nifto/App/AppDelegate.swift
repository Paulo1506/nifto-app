// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit

/// Owns the modules, so that quitting can reach them: Nifto asks before cutting short a
/// command that may leave something half done, then stops every module and quits once their
/// work has ended. Quitting comes from ⌘Q, the Nifto menu or the menu bar panel: all of them
/// go through `applicationShouldTerminate`.
final class AppDelegate: NSObject, NSApplicationDelegate {
    let navigation: AppNavigation
    let permissions: PermissionManager
    let registry: ModuleRegistry
    private var isQuitting = false

    override init() {
        let navigation = AppNavigation()
        self.navigation = navigation
        let permissions = PermissionManager()
        self.permissions = permissions
        registry = ModuleRegistry(
            entries: ModuleCatalog.all,
            context: ModuleContext(
                navigation: navigation, hotKeys: HotKeyCenter(), keyNames: KeyNames(), permissions: permissions))
        super.init()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // Already stopping the modules: the first request answers once they have ended.
        guard !isQuitting else { return .terminateLater }
        // The question is read once: if an action moves on while the alert is open (cleanup,
        // then unused dependencies), it keeps naming the first command. Stop and Quit still
        // stops whatever runs then.
        if let question = registry.quitQuestion, !Self.confirm(question) {
            return .terminateCancel
        }
        isQuitting = true
        Task {
            await registry.stopForQuit()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    /// HIG (Alerts): the title says what stops, the button names the action ("Stop and Quit"),
    /// and "Cancel" cancels. Stopping may leave a package half done, which the user did not
    /// choose: the destructive style, and no default button, so Return quits nothing before
    /// the message is read. Escape cancels. The same choices as Stop in the Homebrew window.
    private static func confirm(_ question: QuitQuestion) -> Bool {
        let alert = NSAlert()
        alert.messageText = question.title
        alert.informativeText = question.message
        let stop = alert.addButton(withTitle: String(localized: "Stop and Quit"))
        stop.hasDestructiveAction = true
        stop.keyEquivalent = ""
        let cancel = alert.addButton(withTitle: String(localized: "Cancel"))
        cancel.keyEquivalent = "\u{1b}"
        // Quitting from the menu bar panel leaves Nifto in the background: the alert must show.
        NSApp.activate()
        return alert.runModal() == .alertFirstButtonReturn
    }
}
