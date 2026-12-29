// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoCore
import Observation
import SwiftUI

/// Actions are plain (non-async) methods: each one starts a task that the module keeps, so `stop()` can cancel
/// everything still running when the module is turned off.
@Observable
final class HomebrewModule: NiftoModule {

    var descriptor: ModuleDescriptor { Self.descriptor }

    // MARK: State read by the views

    let client: BrewClient
    let session: BrewSession
    let services: ServicesStore
    let taps: TapsStore
    let updates: UpdatesStore
    let brewSettings: BrewSettingsStore
    private(set) var brewVersion: String?
    private(set) var installed: [BrewPackage] = [] {
        didSet {
            dependencyLookup = BrewDependencyLookup(installed)
            dependents = dependencyLookup.dependents(in: installed)
        }
    }
    private(set) var dependencyLookup = BrewDependencyLookup([])
    private(set) var dependents: [String: [String]] = [:]
    /// Installed packages brew leaves out of `installed`, because it refuses to load them.
    private(set) var hidden: [BrewHiddenPackage] = []
    var outdated: [BrewOutdatedPackage] { updates.packages }
    private(set) var updateDate = HomebrewUpdateDate.notRead
    var lastUpdate: Date? {
        get { updateDate.date }
        set { updateDate = newValue.map(HomebrewUpdateDate.known) ?? .never }
    }
    private(set) var searchResults: SearchResults?
    /// The search asked for, which may still run while `searchResults` shows an older one.
    private var searchRequest: SearchRequest?
    private(set) var cleanupPreview: BrewCleanupPreview?
    private(set) var fullCleanupPreview: BrewCleanupPreview?
    private(set) var autoremovePreview: [String]?
    private(set) var doctorResult: DoctorResult?
    private(set) var uninstallPlan: UninstallPlan?
    var sourceRemoval: SourceRemoval?
    var analytics: AnalyticsSetting = .notLoaded
    var analyticsChangeFailed = false

    private var loadingCount = 0
    var isLoading: Bool { loadingCount > 0 }
    var isBusy: Bool { isLoading || session.isRunning }
    /// From `brew update` until the list of updates is read again: the status line shows it.
    private(set) var isUpdatingHomebrew = false
    /// Searches still running: a search replaced by a newer one ends first.
    private var searchingCount = 0
    var isSearching: Bool { searchingCount > 0 }
    private(set) var isPreparingUninstall = false
    var isPreparingRemoval = false

    // MARK: Task bookkeeping

    @ObservationIgnored private var tasks: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var reloadTask: Task<Void, Never>?
    @ObservationIgnored private var searchTask: Task<Void, Never>?
    @ObservationIgnored var analyticsLoad: Task<Void, Never>?
    /// The loop of the automatic check and what wakes it. Not in `tasks`: they never end by themselves, and
    /// `waitUntilIdle()` would wait for them.
    @ObservationIgnored private var checkTasks: [Task<Void, Never>] = []

    // MARK: Automatic check

    @ObservationIgnored let checkConditions: AutomaticCheckConditions
    /// When this module started, with Nifto or later: the first check leaves it time to read the packages.
    @ObservationIgnored let launchedAt: Date
    var checkRecord: AutomaticCheckRecord
    @ObservationIgnored var checkPostponedAt: Date?

    /// brew was found before this runs. Were it removed in between, its commands would fail with a clear error.
    convenience init() {
        let fallback = BrewClient(executable: URL(filePath: BrewClient.knownLocations[0]))
        self.init(client: BrewClient.locate() ?? fallback, defaults: .standard)
    }

    init(
        client: BrewClient, defaults: UserDefaults,
        checkConditions: AutomaticCheckConditions = AutomaticCheckConditions(), launchedAt: Date = .now
    ) {
        self.client = client
        self.checkConditions = checkConditions
        self.launchedAt = launchedAt
        self.checkRecord = AutomaticCheckRecord(defaults: defaults)
        self.session = BrewSession(client: client)
        self.services = ServicesStore(client: client, session: session)
        self.taps = TapsStore(client: client)
        self.updates = UpdatesStore(session: session)
        self.brewSettings = BrewSettingsStore(client: client)
    }

    // MARK: NiftoModule

    func start() {
        reload()
        checkTasks = startAutomaticCheck()
    }

    /// Each task removes itself from `tasks` once it has actually ended (its brew process terminated), not before.
    func stop() {
        for task in checkTasks + tasks.values { task.cancel() }
        checkTasks = []
        searchTask = nil
    }

    /// Waits until brew has cleaned up and ended. Without it, brew ran on alone after Nifto quit and failed partway
    /// (measured: exit 1 when Nifto quit during a download, exit 0 when it stayed open).
    func stopForQuit() async {
        session.cancel()
        stop()
        await waitUntilIdle()
    }

    func waitUntilIdle() async {
        while let task = tasks.values.first {
            await task.value
        }
    }

    func makeMainView() -> AnyView { AnyView(HomebrewView(model: self)) }

    func makeSettingsView() -> AnyView? { AnyView(HomebrewSettingsView(model: self)) }

    // MARK: Actions called by the views

    func reload() {
        launch { await $0.performReload() }
    }

    func updateHomebrew() {
        launch { await $0.performUpdateHomebrew() }
    }

    func search(_ query: String) {
        let request = SearchRequest(query: query.trimmingCharacters(in: .whitespaces), limit: Self.searchDetailLimit)
        run(request, reusing: nil)
    }

    func clearSearch() {
        searchTask?.cancel()
        searchRequest = nil
        searchResults = nil
    }

    func showMoreResults() {
        guard var request = searchRequest, let results = searchResults, request.isAnswered(by: results) else { return }
        request.limit = results.limit + Self.searchDetailLimit
        run(request, reusing: results.matches)
    }

    func previewCleanup() {
        launch { await $0.performPreviewCleanup() }
    }

    func upgrade(_ packages: [BrewPackageRef] = []) {
        let kinds = Set(packages.map(\.kind))
        services.noteUpgrade(of: installedPackages(upgradedBy: packages))
        runPackageCommand {
            [try BrewWrite.upgrade(packages.map(\.name), kind: kinds.count == 1 ? kinds.first : nil)]
        }
    }

    func pin(_ packages: [BrewPackageRef]) {
        runPackageCommand { try packages.byKind().map { try BrewWrite.pin($0.names, kind: $0.kind) } }
    }

    func unpin(_ packages: [BrewPackageRef]) {
        runPackageCommand { try packages.byKind().map { try BrewWrite.unpin($0.names, kind: $0.kind) } }
    }

    func install(_ package: BrewPackageRef) {
        runPackageCommand { [try BrewWrite.install(package.name, kind: package.kind)] }
    }

    func prepareUninstall(_ ids: Set<BrewPackage.ID>) {
        let packages = installed.filter { ids.contains($0.id) }
        guard !packages.isEmpty, !isPreparingQuestion else { return }
        isPreparingUninstall = true
        launch { await $0.performPrepareUninstall(packages) }
    }

    func cancelUninstall() {
        uninstallPlan = nil
    }

    func confirmUninstall(includingNeeded: Bool) {
        guard let plan = uninstallPlan else { return }
        uninstallPlan = nil
        let toStop = plan.servicesToStop(includingNeeded: includingNeeded)
        runPackageCommand(
            onlyIf: { await $0.services.stopBeforeUninstall(toStop) },
            { try plan.writes(includingNeeded: includingNeeded) })
    }

    /// The services of the unused dependencies are stopped only once the cleanup succeeded, and the dependencies go
    /// only if the stop took.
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

    /// `brew doctor` exits with 1 when it has warnings (Homebrew 7.0.21): that is a result, not a failure.
    func doctor() {
        launch { module in
            module.doctorResult = nil
            guard case .succeeded(let result) = await module.perform([.doctor]) else { return }
            module.doctorResult = result.succeeded ? .healthy : .foundPossibleProblems
        }
    }

    // MARK: Helpers

    /// Reloads also after a failure or a stop: a half-done "Upgrade All" still changed packages.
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
            if write == .update, case .failed(let failure) = outcome { checkRecord.keep(failure) }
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

    /// The cleanup analysis is refreshed only once it has been loaded: it runs brew four times, in parallel.
    func refresh(_ areas: BrewArea, sourcesChanged: Bool) async {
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

    private func run(_ request: SearchRequest, reusing matches: BrewSearchMatches?) {
        searchRequest = request
        searchTask?.cancel()
        searchTask = launch { await $0.performSearch(request, reusing: matches) }
    }

    private func whileLoading(_ work: () async throws -> Void) async {
        loadingCount += 1
        defer { loadingCount -= 1 }
        do {
            try await work()
        } catch {
            session.reportRead(error)
        }
    }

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

extension HomebrewModule {
    /// Cancels any reload already in progress and starts a new one, so the result always
    /// reflects the latest changes (e.g. right after an upgrade). Cancelling the caller
    /// (`stop()`) cancels the reload too: awaiting a task does not pass cancellation on by itself.
    func performReload() async {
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
        async let settings = brewSettings.read()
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
        let date = await client.lastSuccessfulUpdate(settings: await settings)
        guard !Task.isCancelled else { return }
        lastUpdate = date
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
        guard case .succeeded = await perform([.update]) else { return }
        if checkRecord.lastFailure?.isRepaired(by: lastUpdate, now: .now) == true { checkRecord.clearFailure() }
    }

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
