// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoCore
import Observation
import SwiftUI

/// Homebrew module: state and actions. Views only read this and call its methods.
///
/// Actions are plain (non-async) methods: each one starts a task that the module keeps,
/// so `stop()` can cancel everything still running when the module is turned off.
/// Commands the user follows live go through `session`; after each one, the module reloads
/// what it declared it changes (`BrewWrite.changes`).
@Observable
final class HomebrewModule: NiftoModule {

    static let descriptor = ModuleDescriptor(
        id: "homebrew",
        name: LocalizedStringResource("Homebrew"),
        summary: LocalizedStringResource("Update, clean and install packages"),
        symbol: "mug",
        permissions: [],
        enabledByDefault: true
    )

    /// The module needs the `brew` command: without it, it is unavailable rather than off.
    static func requirement() -> UnmetRequirement? {
        guard BrewClient.locate() == nil else { return nil }
        return UnmetRequirement(
            message: "Homebrew is not installed",
            actionTitle: "Get Homebrew",
            url: URL(string: "https://brew.sh")
        )
    }

    var descriptor: ModuleDescriptor { Self.descriptor }

    // MARK: State read by the views

    let client: BrewClient
    /// Runs the commands shown in the output panel, one at a time, and holds the error banner.
    let session: BrewSession
    private(set) var brewVersion: String?
    private(set) var installed: [BrewPackage] = [] {
        didSet {
            dependencyLookup = BrewDependencyLookup(installed)
            dependents = dependencyLookup.dependents(in: installed)
        }
    }
    /// Finds the installed formula a dependency names ("Depends on" in the details).
    private(set) var dependencyLookup = BrewDependencyLookup([])
    /// For each installed package, those that need it directly ("Used by" in the details).
    private(set) var dependents: [String: [String]] = [:]
    /// Installed packages brew leaves out of `installed`, because it refuses to load them.
    private(set) var hidden: [BrewHiddenPackage] = []
    private(set) var outdated: [BrewOutdatedPackage] = []
    /// When Homebrew and its catalogue were last updated, by Nifto or in Terminal.
    private(set) var lastUpdate: Date?
    /// Packages found by the last search that are not installed, with their details.
    private(set) var searchResults: SearchResults?
    private(set) var cleanupPreview: BrewCleanupPreview?
    private(set) var autoremovePreview: [String]?
    /// Result of the last `brew doctor`, `nil` until it ran.
    private(set) var doctorResult: DoctorResult?
    /// What uninstalling the selection would do, shown for confirmation. `nil`: nothing to confirm.
    private(set) var uninstallPlan: UninstallPlan?
    /// Homebrew's analytics setting, read when Settings › Homebrew shows.
    private(set) var analytics: AnalyticsSetting = .notLoaded
    /// The last change asked in Settings did not happen: brew failed, or read back otherwise.
    private(set) var analyticsChangeFailed = false

    /// Number of read operations in progress (several can overlap).
    private var loadingCount = 0
    var isLoading: Bool { loadingCount > 0 }
    var isBusy: Bool { isLoading || session.isRunning }
    /// From `brew update` until the list of updates is read again: the status line shows it.
    private(set) var isUpdatingHomebrew = false
    // Each control below shows its own progress, in place of its icon.
    private(set) var isSearching = false
    private(set) var isPreparingUninstall = false

    // MARK: Settings

    @ObservationIgnored private let defaults: UserDefaults

    /// Also delete every downloaded file in the cache when cleaning up.
    var pruneAllCache: Bool {
        didSet { defaults.set(pruneAllCache, forKey: Key.pruneAllCache) }
    }

    private enum Key {
        static let pruneAllCache = "homebrew.pruneAllCache"
    }

    // MARK: Task bookkeeping

    @ObservationIgnored private var tasks: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var reloadTask: Task<Void, Never>?
    @ObservationIgnored private var searchTask: Task<Void, Never>?
    @ObservationIgnored private var analyticsLoad: Task<Void, Never>?

    /// The registry creates the module only once `requirement()` found brew, so the client is
    /// always there. Were brew removed in between, its commands would fail with a clear error.
    convenience init() {
        let fallback = BrewClient(executable: URL(filePath: BrewClient.knownLocations[0]))
        self.init(client: BrewClient.locate() ?? fallback)
    }

    init(client: BrewClient, defaults: UserDefaults = .standard) {
        self.client = client
        self.session = BrewSession(client: client)
        self.defaults = defaults
        // Value used until the user changes it (never written to disk).
        defaults.register(defaults: [Key.pruneAllCache: false])
        pruneAllCache = defaults.bool(forKey: Key.pruneAllCache)
    }

    // MARK: NiftoModule

    func start() {
        reload()
    }

    /// Cancels every running action. Each task removes itself from `tasks` once it has
    /// actually ended (its brew process terminated), not before.
    func stop() {
        for task in tasks.values { task.cancel() }
        reloadTask?.cancel()
        reloadTask = nil
        searchTask = nil
    }

    /// Waits until every action started so far has ended, cancelled ones included.
    /// Views never need it; tests use it to check the state after an action.
    func waitUntilIdle() async {
        while let task = tasks.values.first {
            await task.value
        }
    }

    var statusBadge: String? {
        upgradable.isEmpty ? nil : String(localized: "Updates available: \(upgradable.count)")
    }

    var sidebarBadge: Int { upgradable.count }

    func makeMainView() -> AnyView { AnyView(HomebrewView(model: self)) }

    func makeSettingsView() -> AnyView? { AnyView(HomebrewSettingsView(model: self)) }

    // MARK: Actions called by the views

    /// Reloads installed and outdated packages (fast, no network).
    func reload() {
        launch { await $0.performReload() }
    }

    /// Updates Homebrew and its catalogue (`brew update`, network), then lists outdated
    /// packages: without the fresh catalogue, that list would be out of date.
    func updateHomebrew() {
        launch { await $0.performUpdateHomebrew() }
    }

    /// Searches formulae and casks. A new search cancels the previous one.
    func search(_ query: String) {
        searchTask?.cancel()
        searchTask = launch { await $0.performSearch(query) }
    }

    func previewCleanup() {
        launch { await $0.performPreviewCleanup() }
    }

    /// Upgrades the given packages, or every outdated one when `packages` is empty.
    func upgrade(_ packages: [BrewPackageRef] = []) {
        let kinds = Set(packages.map(\.kind))
        runPackageCommand {
            [try BrewWrite.upgrade(packages.map(\.name), kind: kinds.count == 1 ? kinds.first : nil)]
        }
    }

    /// Keeps the packages at their installed version, formulae and casks in one command each.
    func pin(_ packages: [BrewPackageRef]) {
        runPackageCommand { try Self.byKind(packages).map { try BrewWrite.pin($0.names, kind: $0.kind) } }
    }

    func unpin(_ packages: [BrewPackageRef]) {
        runPackageCommand { try Self.byKind(packages).map { try BrewWrite.unpin($0.names, kind: $0.kind) } }
    }

    /// brew takes one kind per command (`--formula` or `--cask`).
    private static func byKind(_ packages: [BrewPackageRef]) -> [(kind: BrewPackageKind, names: [String])] {
        BrewPackageKind.allCases.compactMap { kind in
            let names = packages.filter { $0.kind == kind }.map(\.name)
            return names.isEmpty ? nil : (kind, names)
        }
    }

    func install(_ package: BrewPackageRef) {
        runPackageCommand { [try BrewWrite.install(package.name, kind: package.kind)] }
    }

    /// Measures the selected packages and looks for installed packages that need them, then
    /// shows the result for confirmation (`uninstallPlan`). Nothing is removed yet.
    func prepareUninstall(_ ids: Set<BrewPackage.ID>) {
        let packages = installed.filter { ids.contains($0.id) }
        guard !packages.isEmpty, !isPreparingUninstall else { return }
        launch { await $0.performPrepareUninstall(packages) }
    }

    func cancelUninstall() {
        uninstallPlan = nil
    }

    /// Uninstalls what the user confirmed. `includingNeeded`: also the packages others need
    /// ("Uninstall All"); otherwise only the safe ones (they kept the others).
    func confirmUninstall(includingNeeded: Bool) {
        guard let plan = uninstallPlan else { return }
        uninstallPlan = nil
        let items = includingNeeded ? plan.items : plan.safe
        let force = includingNeeded && !plan.needed.isEmpty
        runPackageCommand {
            // brew refuses a pinned package ("You must unpin it to uninstall") and still exits
            // with 0, so it would look done: unpin first, as the confirmation said.
            let pinned = items.filter(\.package.isPinned).map(\.package.ref)
            let unpin = try Self.byKind(pinned).map { try BrewWrite.unpin($0.names, kind: $0.kind) }
            let uninstall = try Self.byKind(items.map(\.package.ref)).map {
                try BrewWrite.uninstall($0.names, kind: $0.kind, ignoringDependencies: force && $0.kind == .formula)
            }
            return unpin + uninstall
        }
    }

    /// Removes old versions and the cache, then the unused dependencies the last analysis
    /// listed (the user saw them, by name, before confirming).
    func cleanup() {
        let unused = autoremovePreview ?? []
        let writes = [BrewWrite.cleanup(pruneAllCache: pruneAllCache)] + (unused.isEmpty ? [] : [.autoremove])
        launch { await $0.perform(writes) }
    }

    /// `brew doctor` exits with 1 when it has warnings: that is a result, not a failure.
    func doctor() {
        launch { module in
            module.doctorResult = nil
            guard case .succeeded(let result) = await module.perform([.doctor]) else { return }
            module.doctorResult = result.succeeded ? .healthy : .foundPossibleProblems
        }
    }

    /// Reads Homebrew's analytics setting (two quick reads, no network). A new read replaces
    /// one still running, so an older answer never lands last.
    func loadAnalytics() {
        analyticsLoad?.cancel()
        analyticsLoad = launch { await $0.performLoadAnalytics() }
    }

    /// The new state shows at once; what stays is what brew reports afterwards (its exit code
    /// alone proves nothing: it skips the write without its git config).
    func setAnalytics(_ enabled: Bool) {
        guard canChangeAnalytics else { return }
        analyticsLoad?.cancel()
        let asked: BrewAnalytics = enabled ? .on : .off
        analytics = .loaded(asked)
        analyticsChangeFailed = false
        launch { module in
            // Refused (another command started meanwhile): nothing ran, so nothing reloaded it.
            if case .refused? = await module.perform([.analytics(enabled: enabled)]) {
                await module.performLoadAnalytics()
            }
            guard !Task.isCancelled else { return }
            module.analyticsChangeFailed = module.analytics != .loaded(asked)
        }
    }

    /// Disk space the package takes, measured off the main thread: it walks every file.
    /// `nil` when nothing was found where Homebrew keeps it: better no figure than "Zero KB".
    /// Cancelling the caller (the details moving to another package) stops the measure.
    @concurrent
    nonisolated func diskUsage(of package: BrewPackage) async -> Int64? {
        let bytes = client.diskUsage(of: package)
        return bytes > 0 ? bytes : nil
    }

    // MARK: Helpers

    /// Runs the commands one after the other through the session, stopping at the first one
    /// that does not succeed, then reloads once what the commands that ran declared they
    /// change. Also after a failure or a stop: a half-done "Upgrade All" still changed
    /// packages. Not when the module is turned off (`stop()`): nothing is left to show.
    /// Returns how the last command that was tried ended (`nil` when there was none).
    @discardableResult
    private func perform(_ writes: [BrewWrite]) async -> BrewSession.Outcome? {
        var changed: BrewArea = []
        var last: BrewSession.Outcome?
        for write in writes {
            let outcome = await session.run(write)
            last = outcome
            if outcome.didRun { changed.formUnion(write.changes) }
            guard case .succeeded = outcome else { break }
        }
        // A reload here would only be cancelled, after clearing the version shown.
        if !Task.isCancelled { await refresh(changed) }
        return last
    }

    /// Reloads what changed. Packages and updates come from one load. The cleanup analysis is
    /// refreshed only once it has been loaded (the Maintenance section loads it when the window
    /// first shows): it runs brew twice.
    private func refresh(_ areas: BrewArea) async {
        if areas.contains(.homebrew) { brewVersion = nil }
        if !areas.isDisjoint(with: [.packages, .outdated, .homebrew]) { await performReload() }
        if areas.contains(.maintenance), cleanupPreview != nil { await performPreviewCleanup() }
        if areas.contains(.analytics) { await performLoadAnalytics() }
    }

    /// Counts the operation as loading while it runs, and reports its error.
    private func whileLoading(_ work: () async throws -> Void) async {
        loadingCount += 1
        defer { loadingCount -= 1 }
        do {
            try await work()
        } catch {
            session.report(error)
        }
    }

    /// Builds the commands (refusing an invalid name without running brew), then runs them.
    private func runPackageCommand(_ commands: @escaping () throws -> [BrewWrite]) {
        launch { module in
            let writes: [BrewWrite]
            do {
                writes = try commands()
            } catch {
                module.session.report(error)
                return
            }
            await module.perform(writes)
        }
    }

    /// Starts a task the module keeps until it ends, or until `stop()` cancels it.
    @discardableResult
    private func launch(_ work: @escaping (HomebrewModule) async -> Void) -> Task<Void, Never> {
        let id = UUID()
        let task = Task { [weak self] in
            guard let self else { return }
            await work(self)
            self.tasks[id] = nil
        }
        tasks[id] = task
        return task
    }
}

// MARK: - Work

/// The work behind each action. Same file, so it keeps access to the private state.
extension HomebrewModule {
    /// Cancels any reload already in progress and starts a new one, so the result always
    /// reflects the latest changes (e.g. right after an upgrade). Cancelling the caller
    /// (`stop()`) cancels the reload too: awaiting a task does not pass cancellation on by itself.
    private func performReload() async {
        reloadTask?.cancel()
        let task = Task { await self.loadPackages() }
        reloadTask = task
        await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
        if reloadTask == task {
            reloadTask = nil
        }
    }

    private func loadPackages() async {
        await whileLoading {
            if brewVersion == nil {
                let version = try await client.version()
                brewVersion = version.replacingOccurrences(of: "Homebrew ", with: "")
            }
            async let packages = client.installedPackages()
            async let updates = client.outdatedPackages()
            // The check for hidden packages runs while `outdated` (the slowest read) is awaited.
            async let listed = try? client.listedPackages()
            installed = try await packages
            let listedNames = await listed
            async let found = Self.hiddenPackages(client: client, listed: listedNames, loaded: installed)
            outdated = try await updates
            lastUpdate = client.lastUpdate
            let hiddenFound = await found
            // A reload replaced by a newer one leaves the note as it is.
            if !Task.isCancelled { hidden = hiddenFound }
        }
    }

    /// Secondary: the list is shown even when this check fails, and then shows no hidden package.
    nonisolated private static func hiddenPackages(
        client: BrewClient, listed: [BrewPackageKind: [String]]?, loaded: [BrewPackage]
    ) async -> [BrewHiddenPackage] {
        guard let listed else { return [] }
        return (try? await client.hiddenPackages(listed: listed, loaded: loaded)) ?? []
    }

    private func performUpdateHomebrew() async {
        guard !isUpdatingHomebrew else { return }
        isUpdatingHomebrew = true
        defer { isUpdatingHomebrew = false }
        await perform([.update])
    }

    /// Lists the names brew finds, then fetches the details of those not installed (the
    /// installed ones are already listed). A few at most: the list is a preview, refined by typing.
    private func performSearch(_ query: String) async {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard BrewValidation.isValidSearchQuery(trimmed) else {
            searchResults = nil
            return
        }
        isSearching = true
        defer { isSearching = false }
        await whileLoading {
            let names = try await client.search(trimmed)
            var found: [BrewPackage] = []
            for (kind, list) in [(BrewPackageKind.formula, names.formulae), (.cask, names.casks)] {
                let missing = Array(list.filter { !isInstalled($0, kind: kind) }.prefix(Self.searchDetailLimit))
                found += try await details(of: missing, kind: kind)
            }
            try Task.checkCancellation()
            searchResults = SearchResults(query: trimmed, packages: found)
        }
    }

    static let searchDetailLimit = 25

    /// Details of packages that are not installed. A name brew cannot describe (e.g. from a
    /// tap it refuses to load) still shows, with its name only.
    private func details(of names: [String], kind: BrewPackageKind) async throws -> [BrewPackage] {
        do {
            return try await client.packages(named: names, kind: kind)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            return names.map {
                BrewPackage(
                    kind: kind, name: $0, displayName: $0, summary: nil, installedVersion: "?",
                    latestVersion: nil, isOutdated: false, isPinned: false, installedOnRequest: true, homepage: nil)
            }
        }
    }

    private func performPrepareUninstall(_ packages: [BrewPackage]) async {
        isPreparingUninstall = true
        defer { isPreparingUninstall = false }
        // All at once, each off the main thread.
        async let sizes = withTaskGroup(of: (BrewPackage.ID, Int64?).self) { group in
            for package in packages {
                group.addTask { (package.id, await self.diskUsage(of: package)) }
            }
            return await group.reduce(into: [BrewPackage.ID: Int64]()) { $0[$1.0] = $1.1 }
        }
        // What `brew uses` says, which may differ from the details' `dependents`.
        var brewDependents: [BrewPackage.ID: [String]] = [:]
        for package in packages where package.kind == .formula {
            // Unknown is not "needed by nothing": brew itself still refuses to break others.
            // Short names ("sentry-wizard", not "getsentry/tools/sentry-wizard"), as in the list.
            brewDependents[package.id] = ((try? await client.dependents(of: package.name)) ?? [])
                .map(BrewPackageRef.shortName)
        }
        let measured = await sizes
        guard !Task.isCancelled else { return }
        uninstallPlan = UninstallPlan(
            items: packages.map {
                UninstallPlan.Item(package: $0, size: measured[$0.id])
            },
            dependents: brewDependents
        )
    }

    /// Quiet on failure: Settings says it could not be read; the rest of the module works on.
    private func performLoadAnalytics() async {
        let read = try? await client.analytics()
        // `try?` also swallows a cancellation: a module turned off writes nothing.
        guard !Task.isCancelled else { return }
        analytics = read.map(AnalyticsSetting.loaded) ?? .unreadable
    }

    private func performPreviewCleanup() async {
        await whileLoading {
            cleanupPreview = try await client.cleanupPreview()
            autoremovePreview = try await client.autoremovePreview()
        }
    }
}
