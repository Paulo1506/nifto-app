// SPDX-License-Identifier: GPL-3.0-or-later

import NiftoCore

extension HomebrewModule {
    /// What uninstalling these packages would do: their sizes, the packages that need them, their
    /// services. nil when the module was turned off meanwhile.
    func planUninstall(_ packages: [BrewPackage]) async -> UninstallPlan? {
        // All at once, each off the main thread.
        async let sizes = withTaskGroup(of: (BrewPackage.ID, Int64?).self) { group in
            for package in packages {
                group.addTask { (package.id, await self.diskUsage(of: package)) }
            }
            return await group.reduce(into: [BrewPackage.ID: Int64]()) { $0[$1.0] = $1.1 }
        }
        // What `brew uses` says, which may differ from the details' `dependents`.
        var brewDependents: [BrewPackage.ID: [String]] = [:]
        var unchecked: Set<BrewPackage.ID> = []
        for package in packages where package.kind == .formula {
            // A failed check is not "needed by nothing": the confirmation says it failed, and the
            // package is never forced (`UninstallPlan.writes`), so brew's own check still
            // refuses it if others need it.
            guard let names = try? await client.dependents(of: package.name) else {
                unchecked.insert(package.id)
                continue
            }
            // Short names ("sentry-wizard", not "getsentry/tools/sentry-wizard"), as in the list.
            brewDependents[package.id] = names.map(BrewPackageRef.shortName)
        }
        let measured = await sizes
        guard !Task.isCancelled else { return nil }
        return UninstallPlan(
            items: packages.map {
                UninstallPlan.Item(package: $0, size: measured[$0.id], service: services.service(for: $0))
            },
            dependents: brewDependents,
            unchecked: unchecked
        )
    }
}
