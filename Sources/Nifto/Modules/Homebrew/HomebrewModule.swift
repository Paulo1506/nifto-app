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

    var descriptor: ModuleDescriptor { Self.descriptor }

    // MARK: State read by the views

    let client: BrewClient
    /// Runs the commands shown in the output panel, one at a time, and holds the error banner.
    let session: BrewSession
    /// The formulae's services, read with the packages.
    let services: ServicesStore
    /// The sources of packages, read when a view asks for them or after a command about them.
    let taps: TapsStore
    /// The packages with an update, read with the packages.
    let updates: UpdatesStore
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
    var outdated: [BrewOutdatedPackage] { updates.packages }
    /// When brew last had a fresh catalogue, updated by Nifto or in Terminal.
    private(set) var lastUpdate: Date?
    /// What the last search that ended found: the names, and the details of those not installed.
    private(set) var searchResults: SearchResults?
    /// The search asked for, which may still run while `searchResults` shows an older one.
    private var searchRequest: SearchRequest?
    private(set) var cleanupPreview: BrewCleanupPreview?
    /// The same analysis with every downloaded file (`--prune=all`).
    private(set) var fullCleanupPreview: BrewCleanupPreview?
    private(set) var autoremovePreview: [String]?
    /// Result of the last `brew doctor`, `nil` until it ran.
    private(set) var doctorResult: DoctorResult?
    /// What uninstalling the selection would do, shown for confirmation. `nil`: nothing to confirm.
    private(set) var uninstallPlan: UninstallPlan?
    /// What removing a source would do, shown for confirmation. `nil`: nothing to confirm.
    var sourceRemoval: SourceRemoval?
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
    /// Searches still running: a search replaced by a newer one ends first.
    private var searchingCount = 0
    // Each control below shows its own progress, in place of its icon.
    var isSearching: Bool { searchingCount > 0 }
    private(set) var isPreparingUninstall = false
    var isPreparingRemoval = false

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

    init(client: BrewClient) {
        self.client = client
        self.session = BrewSession(client: client)
        self.services = ServicesStore(client: client, session: session)
        self.taps = TapsStore(client: client)
        self.updates = UpdatesStore(session: session)
    }

    // MARK: NiftoModule

    func start() {
        reload()
    }

    /// Cancels every running action, the reload included (`performReload` passes the
    /// cancellation on). Each task removes itself from `tasks` once it has actually ended (its
    /// brew process terminated), not before.
    func stop() {
        for task in tasks.values { task.cancel() }
        searchTask = nil
    }

    /// brew gets the interrupt, as with Control-C, and Nifto waits until it has cleaned up and
    /// ended; meanwhile the Homebrew line says "Stopping…". Without it, brew ran on alone after
    /// Nifto quit and failed partway (measured: exit 1 when Nifto quit during a download, exit 0
    /// when it stayed open).
    func stopForQuit() async {
        session.cancel()
        stop()
        await waitUntilIdle()
    }

    /// Waits until every action started so far has ended, cancelled ones included.
    /// Views never need it; quitting and tests do.
    func waitUntilIdle() async {
        while let task = tasks.values.first {
            await task.value
        }
    }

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

    /// Searches formulae and casks, by name and by description. A new search cancels the
    /// previous one.
    func search(_ query: String) {
        let request = SearchRequest(query: query.trimmingCharacters(in: .whitespaces), limit: Self.searchDetailLimit)
        run(request, reusing: nil)
    }

    /// The search field is empty: no search is on screen any more, and none runs again.
    func clearSearch() {
        searchTask?.cancel()
        searchRequest = nil
        searchResults = nil
    }

    /// Fetches the details of more of the names the search on screen found, without searching
    /// brew again (Show More).
    func showMoreResults() {
        guard var request = searchRequest, let results = searchResults, request.isAnswered(by: results) else { return }
        request.limit = results.limit + Self.searchDetailLimit
        run(request, reusing: results.matches)
    }

    func previewCleanup() {
        launch { await $0.performPreviewCleanup() }
    }

    /// Upgrades the given packages, or every outdated one when `packages` is empty.
    func upgrade(_ packages: [BrewPackageRef] = []) {
        let kinds = Set(packages.map(\.kind))
        services.noteUpgrade(of: installedPackages(upgradedBy: packages))
        runPackageCommand {
            [try BrewWrite.upgrade(packages.map(\.name), kind: kinds.count == 1 ? kinds.first : nil)]
        }
    }

    /// Keeps the packages at their installed version, formulae and casks in one command each.
    func pin(_ packages: [BrewPackageRef]) {
        runPackageCommand { try packages.byKind().map { try BrewWrite.pin($0.names, kind: $0.kind) } }
    }

    func unpin(_ packages: [BrewPackageRef]) {
        runPackageCommand { try packages.byKind().map { try BrewWrite.unpin($0.names, kind: $0.kind) } }
    }

    func install(_ package: BrewPackageRef) {
        runPackageCommand { [try BrewWrite.install(package.name, kind: package.kind)] }
    }

    /// Measures the selected packages and looks for installed packages that need them, then
    /// shows the result for confirmation (`uninstallPlan`). Nothing is removed yet.
    func prepareUninstall(_ ids: Set<BrewPackage.ID>) {
        let packages = installed.filter { ids.contains($0.id) }
        guard !packages.isEmpty, !isPreparingQuestion else { return }
        isPreparingUninstall = true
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
        let toStop = plan.servicesToStop(includingNeeded: includingNeeded)
        runPackageCommand(
            onlyIf: { await $0.services.stopBeforeUninstall(toStop) },
            { try plan.writes(includingNeeded: includingNeeded) })
    }

    /// Removes old versions and the cache, then the unused dependencies the last analysis
    /// listed, by name (the user saw them before confirming). Their services brew would leave
    /// behind are stopped first, only once the cleanup succeeded, and the dependencies go only
    /// if the stop took. `pruneAllCache`: every downloaded file too, chosen in the confirmation
    /// each time.
    func cleanup(pruneAllCache: Bool) {
        guard let choice = cleanupChoice(pruneAll: pruneAllCache) else { return }
        let toStop = choice.servicesToStop
        runPackageCommand(
            choice.writes,
            before: { module, write in
                guard write.action == .autoremove else { return true }
                return await module.services.stopBeforeUninstall(toStop)
            })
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

    // MARK: Helpers

    /// Runs the commands one after the other through the session, stopping at the first one
    /// that does not succeed, or that `gate` holds back, then reloads once what the commands
    /// that ran declared they change. Also after a failure or a stop: a half-done "Upgrade All"
    /// still changed packages. Not when the module is turned off (`stop()`): nothing is left
    /// to show. Returns how the last command that was tried ended (`nil` when there was none).
    @discardableResult
    func perform(
        _ writes: [BrewWrite], before gate: (BrewWrite) async -> Bool = { _ in true }
    ) async -> BrewSession.Outcome? {
        var changed: BrewArea = []
        var sourcesChanged = false
        var last: BrewSession.Outcome?
        for write in writes {
            guard await gate(write) else { break }
            let outcome = await session.run(write)
            last = outcome
            if outcome.didRun {
                changed.formUnion(write.changes)
                if write.action.isSourceChange { sourcesChanged = true }
            }
            guard case .succeeded = outcome else { break }
        }
        // A reload here would only be cancelled, after clearing the version shown.
        if !Task.isCancelled { await refresh(changed, sourcesChanged: sourcesChanged) }
        return last
    }

    /// Reloads what changed. Packages and updates come from one load. The cleanup analysis is
    /// refreshed only once it has been loaded (the Maintenance section loads it when the window
    /// first shows): it runs brew four times, in parallel. The sources are read again only
    /// once a view asked for them, or after a command about them (`sourcesChanged`), whose result is
    /// checked on that read.
    private func refresh(_ areas: BrewArea, sourcesChanged: Bool) async {
        if areas.contains(.homebrew) { brewVersion = nil }
        let readsSources = areas.contains(.taps) && (taps.wasRead || sourcesChanged)
        // Counted as loading: a command started before the check of this one could make it wrong.
        if readsSources { loadingCount += 1 }
        async let sourcesRead: Bool? = readsSources ? taps.read() : nil
        if !areas.isDisjoint(with: [.packages, .outdated, .homebrew]) {
            await performReload()  // which reads the services too
        } else if areas.contains(.services) {
            await services.read()
        }
        _ = await sourcesRead
        if readsSources { loadingCount -= 1 }
        if areas.contains(.maintenance), cleanupPreview != nil { await performPreviewCleanup() }
        if areas.contains(.analytics) { await performLoadAnalytics() }
        // The search asked for runs again once the installed packages are read again, so the
        // results say what is installed now. The names brew found for it stay, unless a new
        // catalogue, another source or another trust may find others. `stop()` may have landed
        // during one of the awaits above: a search started now would outlive it.
        if areas.contains(.search), !Task.isCancelled, let request = searchRequest {
            let reusable = request.isAnswered(by: searchResults) && !areas.contains(.homebrew) && !sourcesChanged
            run(request, reusing: reusable ? searchResults?.matches : nil)
        }
    }

    /// Runs `request`, in place of any search still running. `matches`: the names brew already
    /// found for it, to fetch details without searching brew again.
    private func run(_ request: SearchRequest, reusing matches: BrewSearchMatches?) {
        searchRequest = request
        searchTask?.cancel()
        searchTask = launch { await $0.performSearch(request, reusing: matches) }
    }

    /// Counts the operation as loading while it runs, and reports its error.
    private func whileLoading(_ work: () async throws -> Void) async {
        loadingCount += 1
        defer { loadingCount -= 1 }
        do {
            try await work()
        } catch {
            session.reportRead(error)
        }
    }

    /// Builds the commands (refusing an invalid name without running brew), then runs them,
    /// once `ready` said they can, each one only if `gate` lets it.
    private func runPackageCommand(
        onlyIf ready: @escaping (HomebrewModule) async -> Bool = { _ in true },
        _ commands: @escaping () throws -> [BrewWrite],
        before gate: @escaping (HomebrewModule, BrewWrite) async -> Bool = { _, _ in true }
    ) {
        launch { module in
            let writes: [BrewWrite]
            do {
                writes = try commands()
            } catch {
                module.session.report(error)
                return
            }
            guard await ready(module) else { return }
            await module.perform(writes) { await gate(module, $0) }
        }
    }

    /// Starts a task the module keeps until it ends, or until `stop()` cancels it (also used by
    /// the module's extensions in other files).
    @discardableResult
    func launch(_ work: @escaping (HomebrewModule) async -> Void) -> Task<Void, Never> {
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
            do {
                try await readPackages()
            } catch {
                try Task.checkCancellation()
                updates.showUnreadable()
                throw error
            }
        }
        // Even when no package could be read, unless this reload was cancelled: replaced by a newer one, or module off.
        let cache = await client.cacheFolder()
        guard !Task.isCancelled else { return }
        lastUpdate = BrewFreshness.lastSuccessfulUpdate(cacheFolder: cache, repositories: client.repositories)
    }

    private func readPackages() async throws {
        if brewVersion == nil {
            let version = try await client.version()
            brewVersion = version.replacingOccurrences(of: "Homebrew ", with: "")
        }
        async let packages = client.installedPackages()
        async let newer = client.outdatedPackages()
        // Services (0.5 s) and hidden packages are read while `outdated`, the slowest, is awaited.
        async let servicesRead = services.read()
        async let listed = try? client.listedPackages()
        installed = try await packages
        let listedNames = await listed
        async let found = Self.hiddenPackages(client: client, listed: listedNames, loaded: installed)
        do {
            updates.show(try await newer)
        } catch {
            // The rest is shown all the same: brew stops here for one package, e.g. a renamed one.
            try Task.checkCancellation()
            updates.showUnreadable(because: error)
        }
        let hiddenFound = await found
        _ = await servicesRead
        // A reload replaced by a newer one leaves the note as it is.
        if !Task.isCancelled { hidden = hiddenFound }
    }

    private func performUpdateHomebrew() async {
        guard !isUpdatingHomebrew else { return }
        isUpdatingHomebrew = true
        defer { isUpdatingHomebrew = false }
        await perform([.update])
    }

    /// Lists the names brew finds (or reuses `matches`), then fetches the details of those not
    /// installed, `request.limit` per search and per kind (the installed ones are already
    /// listed): the list is a preview, refined by typing or Show More.
    private func performSearch(_ request: SearchRequest, reusing matches: BrewSearchMatches?) async {
        guard BrewValidation.isValidSearchQuery(request.query) else {
            searchResults = nil
            return
        }
        searchingCount += 1
        defer { searchingCount -= 1 }
        await whileLoading {
            let found = try await findPackages(
                for: request.query, limit: request.limit, reusing: matches)
            try Task.checkCancellation()
            searchResults = found
        }
    }

    private func performPrepareUninstall(_ packages: [BrewPackage]) async {
        defer { isPreparingUninstall = false }
        guard let plan = await planUninstall(packages) else { return }
        uninstallPlan = plan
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
            // All at once (about a second for each cleanup read): the confirmation shows what
            // goes with or without every downloaded file.
            async let standard = client.cleanupPreview()
            async let pruneAll = client.cleanupPreview(pruneAll: true)
            async let unused = client.autoremovePreview()
            // The confirmation shows the services of the unused dependencies as they are now:
            // about 0.5 s, read while the two cleanup reads run.
            async let servicesRead = services.read()
            (cleanupPreview, fullCleanupPreview, autoremovePreview) = try await (standard, pruneAll, unused)
            _ = await servicesRead
        }
    }
}
