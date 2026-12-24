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
        var brewDependents: [BrewPackage.ID: [UninstallPlan.Dependent]] = [:]
        var unchecked: Set<BrewPackage.ID> = []
        for package in packages where package.kind == .formula {
            // brew fails to read the casks as soon as one needs a formula of an untrusted source: what it
            // said of the formulae still counts.
            async let formulae = try? client.dependents(of: package.name, kind: .formula)
            async let casks = try? client.dependents(of: package.name, kind: .cask)
            let answers = await [formulae, casks]
            // A failed read is not "needed by nothing": the confirmation says it failed, and unless something
            // is known to need the package, it is never forced (`UninstallPlan.writes`), so brew's own
            // check still refuses it.
            if answers.contains(nil) { unchecked.insert(package.id) }
            brewDependents[package.id] = answers.compactMap(\.self).joined().map { ref in
                // Not in the list when it was installed since the list was read: its short name, then.
                let known = installed.first { $0.ref == ref }?.displayName
                return UninstallPlan.Dependent(ref: ref, displayName: known ?? BrewPackageRef.shortName(ref.name))
            }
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
