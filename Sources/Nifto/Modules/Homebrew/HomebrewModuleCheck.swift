// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoCore
import OSLog

extension HomebrewModule {
    private static let checkLogger = Logger(subsystem: "io.github.paulo1506.nifto", category: "homebrew.check")
    /// Leaves room for the package brew may reinstall from source after a major macOS update
    /// (`cmd/update-report.rb:351`, Homebrew 7.0.21).
    private static let checkTimeLimit = Duration.seconds(600)

    var checkDecision: BrewCheckDecision { BrewCheckSchedule.decide(checkClock, every: checkRecord.interval) }

    var isCheckBlockedByBrew: Bool { brewSettings.lastKnown.noAutoUpdate }

    func readBrewSettings() {
        launch { await $0.brewSettings.read() }
    }

    private var checkClock: BrewCheckClock {
        BrewCheckClock(
            now: .now, launchedAt: launchedAt, wokeAt: checkConditions.wokeAt, lastSuccess: lastUpdate,
            lastAttempt: checkRecord.lastAttempt, failureCount: checkRecord.failureCount,
            lastWasBusy: checkRecord.lastWasBusy, postponedAt: checkPostponedAt,
            enabled: checkRecord.isEnabled && !isCheckBlockedByBrew, lowPower: checkConditions.isLowPower,
            constrained: checkConditions.connection.isConstrained, offline: checkConditions.connection.isOffline)
    }

    /// `checkDecision`, just before acting on it: the Mac may have slept since the last time.
    private func decideCheck() -> BrewCheckDecision {
        checkConditions.noticeWake()
        noticeSwitch()
        return checkDecision
    }

    func startAutomaticCheck() -> [Task<Void, Never>] {
        let loop = AutomaticCheckLoop(
            decide: { [weak self] in self?.decideCheck() ?? .off },
            // A task of the module, so that turning it off or quitting stops brew and waits for it.
            work: { [weak self] in await self?.launch { await $0.runCheck() }.value })
        // Not key-value observing: it never reports a key that contains a dot. Any change of any setting comes here.
        let settingChanges = NotificationCenter.default
            .notifications(named: UserDefaults.didChangeNotification).map { _ in () }
        let settingWatch = Task { [weak self] in
            for await _ in settingChanges {
                loop.nudge()
                guard let self else { continue }
                noticeSwitch()
                // The loop waits for the check in progress: it cannot stop it.
                guard !checkRecord.isEnabled else { continue }
                await session.stopBackground()
            }
        }
        let macWatch = checkConditions.watch(
            onWakeOrActivation: { [weak self] in self?.readPackagesQuietly() }, onChange: { loop.nudge() })
        return macWatch + [settingWatch, Task { await loop.run() }]
    }

    private func runCheck() async {
        let settings = await brewSettings.read()
        let before = await client.lastSuccessfulUpdate(settings: settings) ?? lastUpdate
        guard !Task.isCancelled else { return }
        // Updated in Terminal since the last reload: then perhaps nothing is due any more. The packages are read again
        // too, whatever the check does next.
        if BrewFreshness.hasMoved(from: lastUpdate, to: before, now: .now) {
            // Now too: the reload shows nothing while a command of the user changes the packages.
            lastUpdate = before
            await performReload()
        }
        guard !Task.isCancelled, decideCheck() == .runNow else { return }
        if !checkClock.isLastAttemptNewest { checkRecord.resetFailureCount() }

        // Keeps macOS from slowing Nifto down meanwhile (App Nap); the Mac may still go to sleep.
        let activity = ProcessInfo.processInfo.beginActivity(
            options: .userInitiatedAllowingIdleSystemSleep, reason: "Checking for Homebrew updates")
        let outcome = await session.runInBackground(.update, timeLimit: Self.checkTimeLimit)
        ProcessInfo.processInfo.endActivity(activity)
        // Read at once: true when the user joined the check. Their command then reloads everything by itself.
        let isJoined = session.wasLastBackgroundJoined
        guard !Task.isCancelled else { return }

        guard let reads = await settle(outcome, before: before, settings: settings), !isJoined else { return }
        await readAgain(reads)
    }

    private enum CheckReads { case nothing, packages, everything }

    private func settle(
        _ outcome: BrewSession.BackgroundOutcome, before: Date?, settings: BrewEnvSettings?
    ) async -> CheckReads? {
        switch outcome {
        case .skippedBusy:
            postponeCheck(because: "brew is busy")
            return nil
        case .preempted:
            postponeCheck(because: "stopped by a command of the user")
            return .nothing
        case .stopped:
            return .nothing
        case .failed(let failure):
            record(failure)
            // One source out of reach is enough to fail, though brew may have downloaded a new catalogue.
            let after = await client.lastSuccessfulUpdate(settings: settings)
            guard !Task.isCancelled else { return nil }
            return BrewFreshness.hasMoved(from: before, to: after, now: .now) ? .packages : .nothing
        case .succeeded(let result):
            let after = await client.lastSuccessfulUpdate(settings: settings)
            guard !Task.isCancelled else { return nil }
            guard let after else {
                postponeCheck(because: "brew gave no date")
                return .packages
            }
            // Even without news: a command in Terminal may have changed the packages.
            return recordEnd(of: result, before: before, after: after) ? .everything : .packages
        }
    }

    private func readAgain(_ reads: CheckReads) async {
        if reads == .everything {
            await refresh(BrewWrite.update.changes, sourcesChanged: false)
            return
        }
        // The command reads the packages again when it ends.
        guard !isChangingPackages else { return }
        if reads == .packages || updates.areUnreadable || packageReads.isWaiting {
            // Unreadable, now or once a read still running ends: perhaps because brew was updating itself meanwhile.
            // Once: a read that fails again waits for the next check. Never the updates alone: after an upgrade in
            // Terminal, the old version would show with nothing to update.
            await performReload(isQuiet: reads == .nothing)
        }
    }

    /// After an exit code 0, only the date proves that the update worked.
    private func recordEnd(of result: CommandResult, before: Date?, after: Date) -> Bool {
        guard BrewFreshness.hasMoved(from: before, to: after, now: .now) else {
            record(BrewCheckFailure(.other, output: result.standardOutput + result.standardError, date: .now))
            return false
        }
        Self.checkLogger.notice("Check succeeded")
        checkRecord.recordSuccess(at: after)
        lastUpdate = after
        // What brew prints when it saw nothing new (`cmd/update.sh:1162`, Homebrew 7.0.22).
        return !result.standardOutput.contains("Already up-to-date.")
    }

    private func record(_ failure: BrewCheckFailure) {
        Self.checkLogger.notice("Check failed: \(failure.reason.rawValue, privacy: .public)")
        checkRecord.record(failure)
    }

    private func postponeCheck(because reason: String) {
        Self.checkLogger.notice("Check postponed: \(reason, privacy: .public)")
        checkPostponedAt = .now
    }
}
