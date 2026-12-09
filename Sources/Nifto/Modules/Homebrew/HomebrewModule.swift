// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoCore
import OSLog
import Observation
import SwiftUI

/// Homebrew module: state and actions. Views only read this and call its methods.
///
/// Actions are plain (non-async) methods: each one starts a task that the module keeps,
/// so `stop()` can cancel everything still running when the module is turned off.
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
    private(set) var brewVersion: String?
    private(set) var installed: [BrewPackage] = []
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

    struct SearchResults: Equatable {
        let query: String
        let packages: [BrewPackage]
    }

    enum DoctorResult {
        case healthy
        /// Warnings, listed in the output: advice, not a failure.
        case foundPossibleProblems
    }

    /// Number of read operations in progress (several can overlap).
    private var loadingCount = 0
    var isLoading: Bool { loadingCount > 0 }
    /// The brew command running right now, shown to the user. One at a time.
    private(set) var runningCommand: String?
    private(set) var errorMessage: String?
    private(set) var output = OutputLog()

    var isBusy: Bool { isLoading || runningCommand != nil }
    /// Each control shows its own progress, in place of its icon.
    private(set) var isReloading = false
    private(set) var isUpdatingHomebrew = false
    private(set) var isSearching = false
    private(set) var isPreparingUninstall = false

    /// Outdated packages `brew upgrade` will upgrade: pinned ones are skipped.
    var upgradable: [BrewOutdatedPackage] { outdated.filter { !$0.isPinned } }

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
    @ObservationIgnored private lazy var outputCoalescer = OutputCoalescer { [weak self] text in
        self?.output.append(text)
    }

    private static let logger = Logger(subsystem: "io.github.paulo1506.nifto", category: "homebrew")

    /// The registry creates the module only once `requirement()` found brew, so the client is
    /// always there. Were brew removed in between, its commands would fail with a clear error.
    convenience init() {
        let fallback = BrewClient(executable: URL(filePath: BrewClient.knownLocations[0]))
        self.init(client: BrewClient.locate() ?? fallback)
    }

    init(client: BrewClient, defaults: UserDefaults = .standard) {
        self.client = client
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
        isReloading = false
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
            [try BrewClient.upgradeArguments(packages.map(\.name), kind: kinds.count == 1 ? kinds.first : nil)]
        }
    }

    func install(_ package: BrewPackageRef) {
        runPackageCommand { [try BrewClient.installArguments(package.name, kind: package.kind)] }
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
            try BrewPackageKind.allCases.compactMap { kind in
                let names = items.filter { $0.package.kind == kind }.map(\.package.name)
                guard !names.isEmpty else { return nil }
                return try BrewClient.uninstallArguments(
                    names, kind: kind, ignoringDependencies: force && kind == .formula)
            }
        }
    }

    /// Removes old versions and the cache, then the unused dependencies the last analysis
    /// listed (the user saw them, by name, before confirming).
    func cleanup() {
        let unused = autoremovePreview ?? []
        launch { module in
            guard await module.stream(BrewClient.cleanupArguments(pruneAllCache: module.pruneAllCache)) != nil
            else { return }
            if !unused.isEmpty {
                guard await module.stream(["autoremove"]) != nil else { return }
                await module.performReload()
            }
            await module.performPreviewCleanup()
        }
    }

    /// `brew doctor` exits with 1 when it has warnings: that is a result, not a failure.
    func doctor() {
        launch { module in
            module.doctorResult = nil
            guard let result = await module.stream(["doctor"], acceptedExitCodes: [0, 1]) else { return }
            module.doctorResult = result.succeeded ? .healthy : .foundPossibleProblems
        }
    }

    func clearOutput() {
        output.clear()
    }

    func dismissError() {
        errorMessage = nil
    }

    func isInstalled(_ name: String, kind: BrewPackageKind) -> Bool {
        installed.contains { $0.kind == kind && ($0.name == name || $0.displayName == name) }
    }

    // MARK: Helpers

    /// Runs `brew <arguments>`, streaming its output.
    /// Returns the result, or `nil` if the command failed (the error is shown).
    @discardableResult
    private func stream(_ arguments: [String], acceptedExitCodes: Set<Int32> = [0]) async -> CommandResult? {
        guard runningCommand == nil else {
            errorMessage = String(localized: "Another Homebrew command is running. Wait for it to finish.")
            return nil
        }
        let command = (["brew"] + arguments).joined(separator: " ")
        runningCommand = command
        errorMessage = nil
        output.append("\n$ \(command)\n")
        defer {
            outputCoalescer.flush()
            runningCommand = nil
        }

        let coalescer = outputCoalescer
        do {
            return try await client.run(arguments, acceptedExitCodes: acceptedExitCodes) { chunk in
                coalescer.add(chunk)
            }
        } catch {
            show(error)
            return nil
        }
    }

    /// Counts the operation as loading while it runs, and reports its error.
    private func whileLoading(_ work: () async throws -> Void) async {
        loadingCount += 1
        defer { loadingCount -= 1 }
        do {
            try await work()
        } catch {
            show(error)
        }
    }

    /// Builds the commands (refusing an invalid name without running brew), runs them one
    /// after the other, stopping at the first failure, then reloads the lists they changed.
    private func runPackageCommand(_ commands: @escaping () throws -> [[String]]) {
        launch { module in
            let built: [[String]]
            do {
                built = try commands()
            } catch {
                module.show(error)
                return
            }
            var changed = false
            for arguments in built {
                guard await module.stream(arguments) != nil else { break }
                changed = true
            }
            if changed { await module.performReload() }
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

    private func show(_ error: any Error) {
        guard !(error is CancellationError) else { return }
        // The error text can hold paths and the user name: private in the system log.
        Self.logger.error("\(type(of: error), privacy: .public): \(String(describing: error), privacy: .private)")
        errorMessage = Self.message(for: error)
    }

    private static func message(for error: any Error) -> String {
        switch error {
        case BrewError.commandFailed(_, _, .needsAdministratorPassword?):
            String(
                localized: "This package needs your administrator password. Run the command shown below in Terminal.")
        case BrewError.commandFailed(_, _, .requiredByOtherPackages?):
            String(localized: "Other installed packages depend on this one, so it was not removed.")
        case BrewError.commandFailed(_, _, .notFound?):
            String(localized: "No package with this name was found.")
        case BrewError.commandFailed(let code, _, nil):
            String(localized: "The command failed (code \(code)). Details are in the output below.")
        case BrewError.invalidInput:
            String(localized: "This name contains characters Homebrew does not accept.")
        case is BrewParser.ParseError:
            String(localized: "Homebrew returned an unexpected answer. Try again, or run brew doctor.")
        default:
            error.localizedDescription
        }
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
        isReloading = true
        await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
        if reloadTask == task {
            reloadTask = nil
            isReloading = false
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
            installed = try await packages
            outdated = try await updates
            lastUpdate = client.lastUpdate
        }
    }

    private func performUpdateHomebrew() async {
        guard !isUpdatingHomebrew else { return }
        isUpdatingHomebrew = true
        defer { isUpdatingHomebrew = false }
        guard await stream(["update"]) != nil else { return }
        brewVersion = nil
        await performReload()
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
        let client = client
        // Measuring walks every file of a package: off the main thread, all at once.
        async let sizes = withTaskGroup(of: (BrewPackage.ID, Int64).self) { group in
            for package in packages {
                group.addTask { @concurrent in (package.id, client.diskUsage(of: package)) }
            }
            return await group.reduce(into: [BrewPackage.ID: Int64]()) { $0[$1.0] = $1.1 }
        }
        var dependents: [BrewPackage.ID: [String]] = [:]
        for package in packages where package.kind == .formula {
            // Unknown is not "needed by nothing": brew itself still refuses to break others.
            // Short names ("sentry-wizard", not "getsentry/tools/sentry-wizard"), as in the list.
            dependents[package.id] = ((try? await client.dependents(of: package.name)) ?? [])
                .map { $0.split(separator: "/").last.map(String.init) ?? $0 }
        }
        let measured = await sizes
        guard !Task.isCancelled else { return }
        uninstallPlan = UninstallPlan(
            items: packages.map {
                UninstallPlan.Item(package: $0, size: measured[$0.id].flatMap { $0 > 0 ? $0 : nil })
            },
            dependents: dependents
        )
    }

    private func performPreviewCleanup() async {
        await whileLoading {
            cleanupPreview = try await client.cleanupPreview()
            autoremovePreview = try await client.autoremovePreview()
        }
    }
}
