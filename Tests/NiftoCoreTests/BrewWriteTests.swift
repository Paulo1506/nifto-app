// SPDX-License-Identifier: GPL-3.0-or-later

import Testing

@testable import NiftoCore

@Suite("BrewWrite")
struct BrewWriteTests {

    @Test func buildsTheArguments() throws {
        #expect(try BrewWrite.upgrade([], kind: nil).arguments == ["upgrade"])
        #expect(try BrewWrite.upgrade(["wget"], kind: .formula).arguments == ["upgrade", "--formula", "wget"])
        #expect(try BrewWrite.upgrade(["wget", "firefox"], kind: nil).arguments == ["upgrade", "wget", "firefox"])
        #expect(try BrewWrite.install("firefox", kind: .cask).arguments == ["install", "--cask", "firefox"])
        #expect(try BrewWrite.uninstall(["wget"], kind: .formula).arguments == ["uninstall", "--formula", "wget"])
        #expect(
            try BrewWrite.uninstall(["abseil", "jq"], kind: .formula, ignoringDependencies: true).arguments
                == ["uninstall", "--formula", "abseil", "jq", "--ignore-dependencies"])
        #expect(BrewWrite.cleanup(pruneAllCache: true).arguments == ["cleanup", "--prune=all"])
        #expect(BrewWrite.cleanup(pruneAllCache: false).arguments == ["cleanup"])
        #expect(
            try BrewWrite.removeUnused(["lima", "c-ares"]).arguments == ["uninstall", "--formula", "lima", "c-ares"])
        #expect(BrewWrite.update.arguments == ["update"])
        #expect(BrewWrite.doctor.arguments == ["doctor"])
        #expect(try BrewWrite.pin(["wget", "jq"], kind: .formula).arguments == ["pin", "--formula", "wget", "jq"])
        #expect(try BrewWrite.unpin(["firefox"], kind: .cask).arguments == ["unpin", "--cask", "firefox"])
        #expect(BrewWrite.analytics(enabled: true).arguments == ["analytics", "on"])
        #expect(BrewWrite.analytics(enabled: false).arguments == ["analytics", "off"])
    }

    /// One bad name refuses the whole command, and an empty uninstall is never "everything".
    @Test func refusesInvalidNames() {
        #expect(throws: BrewError.self) { try BrewWrite.install("--force", kind: .formula) }
        #expect(throws: BrewError.self) { try BrewWrite.upgrade(["wget", "-rf"], kind: nil) }
        #expect(throws: BrewError.self) { try BrewWrite.uninstall([], kind: .formula) }
        #expect(throws: BrewError.self) { try BrewWrite.pin([], kind: .formula) }
        #expect(throws: BrewError.self) { try BrewWrite.unpin(["--all"], kind: .cask) }
        #expect(throws: BrewError.self) { try BrewWrite.removeUnused([]) }
        #expect(throws: BrewError.self) { try BrewWrite.removeUnused(["lima", "--force"]) }
    }

    @Test func buildsTheSourceArguments() throws {
        let formula = try #require(BrewTrustTarget(kind: .formula, name: "acme/x/y"))
        let cask = try #require(BrewTrustTarget(kind: .cask, name: "acme/x/z"))
        let source = try #require(BrewTrustTarget(kind: .tap, name: "acme/x"))
        #expect(try BrewWrite.addSource("acme/x", remote: nil).arguments == ["tap", "acme/x"])
        // As typed: brew drops the prefix itself.
        #expect(try BrewWrite.addSource("acme/homebrew-x", remote: nil).arguments == ["tap", "acme/homebrew-x"])
        let address = "https://gitlab.com/acme/homebrew-x.git"
        #expect(try BrewWrite.addSource("acme/x", remote: address).arguments == ["tap", "acme/x", address])
        #expect(try BrewWrite.removeSource("acme/x").arguments == ["untap", "acme/x"])
        #expect(BrewWrite.trust(formula).arguments == ["trust", "--formula", "acme/x/y"])
        #expect(BrewWrite.trust(source).arguments == ["trust", "--tap", "acme/x"])
        #expect(BrewWrite.untrust(cask).arguments == ["untrust", "--cask", "acme/x/z"])
        #expect(
            try BrewWrite.untrustDefaultAddress(ofSource: "Acme/homebrew-X").arguments
                == ["untrust", "--tap", "https://github.com/acme/homebrew-x"])
    }

    @Test func refusesBadSources() {
        #expect(throws: BrewError.self) { try BrewWrite.addSource("-x/y", remote: nil) }
        #expect(throws: BrewError.self) { try BrewWrite.addSource("homebrew/core", remote: nil) }
        #expect(throws: BrewError.self) { try BrewWrite.addSource("homebrew/homebrew-cask", remote: nil) }
        #expect(throws: BrewError.self) { try BrewWrite.addSource("homebrew/services", remote: nil) }
        #expect(throws: BrewError.self) { try BrewWrite.addSource("homebrew/homebrew-services", remote: nil) }
        #expect(throws: BrewError.self) { try BrewWrite.addSource("Homebrew/Bundle", remote: nil) }
        #expect(throws: BrewError.self) { try BrewWrite.addSource("acme/x", remote: "--upload-pack=x") }
        #expect(throws: BrewError.self) { try BrewWrite.removeSource("-x/y") }
        #expect(throws: BrewError.self) { try BrewWrite.removeSource("homebrew/core") }
        #expect(throws: BrewError.self) { try BrewWrite.untrustDefaultAddress(ofSource: "-x/y") }
    }

    /// The Cellar and the services are keyed by the short name, and brew cannot resolve a tap
    /// name once its tap is gone.
    @Test func unusedDependenciesAreRemovedByShortName() throws {
        #expect(
            try BrewWrite.removeUnused(["lima", "user/tap/x"]).arguments == ["uninstall", "--formula", "lima", "x"])
    }

    /// The lists reloaded after each command come from here: a missing area leaves a stale
    /// list on screen, an extra one costs a useless brew call.
    @Test func declaresWhatEachCommandChanges() throws {
        let packagesAndUpdates: BrewArea = [.packages, .outdated]
        // Installing or removing changes what a search shows as installed or to install, and
        // what cleanup would free (old versions, dependencies nothing uses any more). Installing
        // "user/repo/x" adds its source and trusts the package; uninstalling it may take that trust away.
        let packagesChanged = packagesAndUpdates.union([.maintenance, .search, .taps])
        // A formula installed, upgraded or removed may bring or take away a service.
        let formulaChanged = packagesChanged.union(.services)
        // An upgrade leaves the old version behind, and may install a new dependency.
        #expect(try BrewWrite.upgrade(["wget"], kind: .formula).changes == formulaChanged)
        #expect(try BrewWrite.install("wget", kind: .formula).changes == formulaChanged)
        #expect(try BrewWrite.uninstall(["wget"], kind: .formula).changes == formulaChanged)
        #expect(BrewWrite.cleanup(pruneAllCache: false).changes == .maintenance)
        // An unused dependency may have a service, stopped before it goes.
        #expect(try BrewWrite.removeUnused(["lima"]).changes == formulaChanged)
        // A new catalogue changes which packages are outdated, brew's own version, what a search
        // finds, and which packages brew can read.
        #expect(BrewWrite.update.changes == [.homebrew, .outdated, .search, .packages, .taps])
        #expect(BrewWrite.doctor.changes.isEmpty)
        // A pinned package leaves the updates brew would install, and comes back when unpinned.
        #expect(try BrewWrite.pin(["wget"], kind: .formula).changes == packagesAndUpdates)
        #expect(try BrewWrite.unpin(["wget"], kind: .formula).changes == packagesAndUpdates)
        // Homebrew's analytics setting, and nothing else.
        #expect(BrewWrite.analytics(enabled: false).changes == .analytics)
        #expect(try BrewWrite.service(.restart, ["colima"]).changes == .services)
    }

    @Test func declaresWhatSourceCommandsChange() throws {
        let target = try #require(BrewTrustTarget(kind: .tap, name: "acme/x"))
        #expect(try BrewWrite.addSource("acme/x", remote: nil).changes == [.taps, .packages, .search])
        // Trust decides which packages brew reads, so everything it says about them.
        let all: BrewArea = [.taps, .packages, .outdated, .search, .services, .maintenance]
        #expect(BrewWrite.trust(target).changes == all)
        #expect(BrewWrite.untrust(target).changes == all)
        #expect(try BrewWrite.untrustDefaultAddress(ofSource: "acme/x").changes == all)
        #expect(try BrewWrite.removeSource("acme/x").changes == all)
    }

    /// Two areas on the same bit would reload one for the other.
    @Test func tapsIsANewArea() {
        let others: BrewArea = [.packages, .outdated, .homebrew, .maintenance, .analytics, .search, .services]
        #expect(BrewArea.taps.rawValue == 1 << 7)
        #expect(BrewArea.taps.isDisjoint(with: others))
    }

    /// `brew doctor` exits with 1 when it only has warnings: a result, not a failure.
    @Test func onlyDoctorAcceptsExitCodeOne() throws {
        #expect(BrewWrite.doctor.acceptedExitCodes == [0, 1])
        #expect(try BrewWrite.upgrade([], kind: nil).acceptedExitCodes == [0])
    }

    @Test func showsTheCommandAsTyped() throws {
        #expect(try BrewWrite.upgrade(["wget"], kind: .formula).commandLine == "brew upgrade --formula wget")
    }

    /// The app names the command from its action ("Stop upgrading wget?"), never from its
    /// arguments: the flags must not leak into the names.
    @Test func namesWhatItDoes() throws {
        #expect(try BrewWrite.upgrade(["wget"], kind: .formula).action == .upgrade(["wget"], .formula))
        #expect(try BrewWrite.upgrade([], kind: nil).action == .upgrade([], nil))
        #expect(try BrewWrite.install("firefox", kind: .cask).action == .install("firefox", .cask))
        let uninstall = try BrewWrite.uninstall(["a", "b"], kind: .formula, ignoringDependencies: true)
        #expect(uninstall.action == .uninstall(["a", "b"]))
        #expect(BrewWrite.cleanup(pruneAllCache: true).action == .cleanup)
        // Its own action: stopping it asks "Stop removing unused dependencies?".
        #expect(try BrewWrite.removeUnused(["lima"]).action == .autoremove)
        #expect(BrewWrite.update.action == .update)
        #expect(BrewWrite.doctor.action == .doctor)
        #expect(try BrewWrite.pin(["wget"], kind: .formula).action == .pin)
        #expect(try BrewWrite.unpin(["wget"], kind: .formula).action == .unpin)
        #expect(BrewWrite.analytics(enabled: true).action == .setAnalytics)
        #expect(try BrewWrite.addSource("acme/x", remote: "https://a.org/x").action == .addSource("acme/x"))
        #expect(try BrewWrite.removeSource("acme/x").action == .removeSource("acme/x"))
        let target = try #require(BrewTrustTarget(kind: .tap, name: "acme/x"))
        #expect(BrewWrite.trust(target).action == .trust)
        #expect(BrewWrite.untrust(target).action == .untrust)
        #expect(try BrewWrite.untrustDefaultAddress(ofSource: "acme/x").action == .untrustDefaultAddress)
    }

    /// After these, the app searches brew again, and reads the sources even if no view asked for them.
    @Test func knowsWhichCommandsChangeTheSources() throws {
        let target = try #require(BrewTrustTarget(kind: .tap, name: "acme/x"))
        let sourceChanges = [
            try BrewWrite.addSource("acme/x", remote: nil), try .removeSource("acme/x"), .trust(target),
            .untrust(target), try .untrustDefaultAddress(ofSource: "acme/x"),
        ]
        for write in sourceChanges { #expect(write.action.isSourceChange, "\(write.commandLine)") }

        let others = [
            try BrewWrite.upgrade([], kind: nil), try .install("wget", kind: .formula),
            try .uninstall(["wget"], kind: .formula), try .pin(["wget"], kind: .formula),
            try .unpin(["wget"], kind: .formula), .cleanup(pruneAllCache: false), try .removeUnused(["lima"]),
            .update, .doctor, .analytics(enabled: true), try .service(.stop, ["redis"]),
        ]
        for write in others { #expect(!write.action.isSourceChange, "\(write.commandLine)") }
    }

    /// One command per kind: formulae then casks by default, in the order asked otherwise.
    @Test func packagesAreGroupedByKind() {
        let refs = [
            BrewPackageRef(name: "app", kind: .cask), BrewPackageRef(name: "jq", kind: .formula),
            BrewPackageRef(name: "wget", kind: .formula),
        ]
        #expect(refs.byKind().map(\.kind) == [.formula, .cask])
        #expect(refs.byKind().first?.names == ["jq", "wget"])
        #expect(refs.byKind([.cask]).map(\.names) == [["app"]])
        #expect([BrewPackageRef]().byKind().isEmpty)
    }
}
